import XCTest
@testable import IndoorAirMapperCore

/// Task b85j, phase 2: the new method on a finished reading and its form, what it saves, and what the screens
/// say. Every curve here is made up from the mass balance; none is a real room's.
final class CO2AirExchangeTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let sensor = "Aranet4 12345"
    private let volume = 40.0

    private func session(minutes: Int) -> CO2Session {
        var made = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil),
                              notes: "", sensorIntervalSeconds: 60)
        made.stoppedAt = at(Double(minutes))
        made.logReadAt = at(Double(minutes + 1))
        return made
    }

    private func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }

    /// One reading a minute from the clean curve, with Aranet4-like noise (`AirExchangeSyntheticReadings`).
    private func minutes(run: Int, seed: UInt64 = 1, clean: (Double) -> Double) -> [CO2SessionMinute] {
        var synthetic = AirExchangeSyntheticReadings(seed: seed)
        let readings = (0..<run).map { minute in
            CO2Reading(time: at(Double(minute)), co2PPM: Int(synthetic.noisy(clean(Double(minute)))), temperatureCelsius: 21 + Double(minute % 2) * 0.1,
                       humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .history)
        }
        return CO2SessionRules.minutes(start: start, stop: at(Double(run)), sensorID: sensor, readings: readings)
    }

    /// The mass balance minute by minute: `people(minute)` breathing at `perPerson` L/s, air changing at `rate`
    /// with air at `background`, from `first` ppm.
    private func balance(first: Double, background: Double, rate: Double, perPerson: Double = PersilyGeneration.adultAtHome,
                         people: @escaping (Double) -> Int) -> (Double) -> Double {
        var curve: [Double] = [first]
        let source = perPerson * 3.6e6 / volume
        for minute in 1..<600 {
            let previous = curve[minute - 1]
            let level = background + Double(people(Double(minute - 1))) * source / rate
            curve.append(level + (previous - level) * exp(-rate / 60))
        }
        return { minute in curve[min(Int(minute), curve.count - 1)] }
    }

    // MARK: Which stretch and which fit

    /// A room that airs out like CAiMIRA's: two people for an hour, then everyone left (the fall question's
    /// answer) and the air changes once an hour with outdoor air. The fall gives the number.
    func testACAiMIRARoomGivesANumberFromTheFall() throws {
        let curve = balance(first: 800, background: 420, rate: 1) { $0 < 60 ? 2 : 0 }
        let built = minutes(run: 240, clean: curve)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2), .init(at: at(60), people: 0, timeSource: .fallAnswer)])
        let result = CO2AirExchange.result(session: session(minutes: 240), minutes: built, air: air, volumeCubicMeters: volume, placement: nil)
        XCTAssertEqual(result.method, .fallAfterEveryoneLeft)
        XCTAssertTrue(result.hasRate, "\(result.reasons)")
        XCTAssertEqual(try XCTUnwrap(result.ratePerHour), 1, accuracy: 0.1)
        XCTAssertEqual(result.incomingAir, .outdoorLike)
        XCTAssertNotNil(result.wholeReadingFit, "the cross-check rides along")
        XCTAssertEqual(try XCTUnwrap(result.wholeReadingFit?.ratePerHour), 1, accuracy: 0.15)
    }

    /// The owner's 3:47 PM shape as t8's test made it (`CO2AirDesignTests.twoThenOne`): two people for 25 minutes,
    /// then one stays, 3 air changes an hour, 430 ppm a person. The fall where one person left is read with the
    /// person still there, after a 15 minute settle (half a time constant, 10, floored at 15). It gives a number once 60 minutes of
    /// fall are left after the settle; on shorter falls it says too short, as the method's minimum data says.
    func testSomeoneWhoStayedGivesANumber() throws {
        let curve: (Double) -> Double = { minute in
            let twoLevel = 420.0 + 2 * 430
            let top = twoLevel - (twoLevel - 876) * exp(-3 * 25 / 60)
            return minute < 25 ? twoLevel - (twoLevel - 876) * exp(-3 * minute / 60) : 850 + (top - 850) * exp(-3 * (minute - 25) / 60)
        }
        for fall in [40, 60, 90, 120] {
            for seed in 1...3 as ClosedRange<UInt64> {
                let built = minutes(run: 25 + fall, seed: seed, clean: curve)
                let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2), .init(at: at(25), people: 1, timeSource: .fallAnswer)])
                let result = CO2AirExchange.result(session: session(minutes: 25 + fall), minutes: built, air: air, volumeCubicMeters: volume, placement: nil)
                print("B85J someone stayed, fall \(fall), seed \(seed): \(AirExchangeText.recorderLine(result, caimira: nil))")
                if fall >= 90 {
                    XCTAssertTrue(result.hasRate, "fall \(fall) seed \(seed): \(result.reasons)")
                    XCTAssertEqual(result.method, .fallAfterEveryoneLeft)
                    XCTAssertEqual(result.peopleDuringFall, 1)
                    XCTAssertEqual(try XCTUnwrap(result.ratePerHour), 3, accuracy: 0.45, "fall \(fall) seed \(seed)")
                } else {
                    XCTAssertFalse(result.hasRate, "fall \(fall) seed \(seed)")
                }
            }
        }
    }

    /// The same shape with an adult's breathing at rest (Persily), in a closed house at 880 ppm: one person
    /// stays and adds only about 110 ppm at 3 an hour, so the reading barely moves. No number is invented.
    func testSomeoneWhoStayedAtRestIsTooLittleToRead() {
        let curve = balance(first: 876, background: 880, rate: 3) { $0 < 25 ? 2 : 1 }
        let built = minutes(run: 115, clean: curve)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2), .init(at: at(25), people: 1)])
        let result = CO2AirExchange.result(session: session(minutes: 115), minutes: built, air: air, volumeCubicMeters: volume, placement: nil)
        print("B85J someone stayed at rest: \(AirExchangeText.recorderLine(result, caimira: nil))")
        XCTAssertFalse(result.hasRate)
    }

    /// Nobody named and no empty stretch: nothing to read, said plainly.
    func testAReadingWithNoPeopleRowsHasNoRate() {
        let built = minutes(run: 120) { _ in 880 }
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 1)])
        let result = CO2AirExchange.result(session: session(minutes: 120), minutes: built, air: air, volumeCubicMeters: volume, placement: nil)
        XCTAssertFalse(result.hasRate)
        XCTAssertNil(AirExchangeText.headline(result))
    }

    func testTheSettleAndStuckMinutesStayOut() {
        let built = minutes(run: 30) { 880 + $0 }
        let readings = CO2AirExchange.readings(built)
        XCTAssertEqual(readings.first?.time, at(Double(CO2SessionRules.settleMinutes)))
        XCTAssertEqual(readings.count, 30 - CO2SessionRules.settleMinutes)
    }

    func testTheFormsRowsAtOneTimeReadAsTheLast() {
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2), .init(at: at(30), people: 1), .init(at: at(30), people: 0)])
        let occupancy = CO2AirExchange.occupancy(air)
        XCTAssertEqual(occupancy.map(\.people), [2, 0])
    }

    // MARK: What is saved

    func testTheResultIsSavedBesideTheCAiMIRAEstimateAndOldFilesStillRead() throws {
        let old = #"{"peopleChanges":[{"at":0,"people":1}],"airChangedAt":[]}"#
        let decoded = try JSONDecoder().decode(CO2SessionAir.self, from: Data(old.utf8))
        XCTAssertNil(decoded.exchange)

        let curve = balance(first: 800, background: 420, rate: 1) { $0 < 60 ? 2 : 0 }
        let built = minutes(run: 240, clean: curve)
        var air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2), .init(at: at(60), people: 0)])
        air.exchange = CO2AirExchange.result(session: session(minutes: 240), minutes: built, air: air, volumeCubicMeters: volume, placement: nil)
        let back = try JSONDecoder().decode(CO2SessionAir.self, from: JSONEncoder().encode(air))
        XCTAssertEqual(back, air)
    }

    // MARK: What the screens say

    private func answer(rate: Double, quality: AirExchangeResult.Quality, background: Double, incoming: AirExchangeResult.IncomingAir) -> AirExchangeResult {
        var result = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        result.quality = quality
        result.reasons = []
        result.ratePerHour = rate
        result.backgroundPPM = background
        result.incomingAir = incoming
        return result
    }

    func testTheAnswerSaysTheRateAndWhatCameIn() {
        let outdoor = answer(rate: 2.7, quality: .good, background: 432, incoming: .outdoorLike)
        XCTAssertEqual(AirExchangeText.headline(outdoor), "About 2.7 air changes an hour")
        XCTAssertEqual(AirExchangeText.detail(outdoor), "A room's worth of fresh air about every 22 minutes.")
        XCTAssertEqual(AirExchangeText.incomingLine(outdoor), "The air coming in held about 430 ppm of CO2, about what outdoor air holds.")
        let house = answer(rate: 0.3, quality: .rough, background: 884, incoming: .houseAir)
        XCTAssertEqual(AirExchangeText.headline(house), "Roughly 0.3 air changes an hour, mostly with the rest of the house")
        XCTAssertEqual(AirExchangeText.detail(house), "A room's worth of air about every 3 hours.")
        XCTAssertEqual(AirExchangeText.incomingLine(house), "The air coming in held about 880 ppm of CO2, so most of it came from other rooms, not outdoors.")
        let unsettled = answer(rate: 0.3, quality: .rough, background: 380, incoming: .unclear)
        XCTAssertNil(AirExchangeText.incomingLine(unsettled))
    }

    func testThePastRowSaysTheNewAnswerFirst() {
        var finished = session(minutes: 240)
        finished.air = CO2SessionAir(peopleChanges: [.init(at: start, people: 1)], exchange: answer(rate: 0.3, quality: .good, background: 880, incoming: .houseAir))
        XCTAssertEqual(CO2SessionText.pastRowAirLine(finished, whyNot: nil), "About 0.3 air changes an hour, mostly with the rest of the house")
        // No rate from the new method: its own reason, never the CAiMIRA refusal or number (the owner, 2026-11-06).
        finished.air?.exchange = AirExchangeResult.nothing(reason: .tooShort, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        finished.air?.refusal = CO2AirRules.Refusal.tooLittleChange.rawValue
        XCTAssertEqual(CO2SessionText.pastRowAirLine(finished, whyNot: nil), AirExchangeText.whyNoRate(finished.air!.exchange!))
    }

    func testStretchesLeftOutAreSaidWithoutHow() {
        var result = answer(rate: 0.3, quality: .good, background: 880, incoming: .houseAir)
        result.setAsides = [AirExchangeSetAside(start: at(10), end: at(40), reason: .breathNearMonitor),
                            AirExchangeSetAside(start: at(100), end: at(160), reason: .monitorOutdoors),
                            AirExchangeSetAside(start: at(100), end: at(115), reason: .missingReadings)]
        let readings = (0..<200).map { AirExchangeReading(time: at(Double($0)), ppm: (120..<140).contains($0) ? 421 : 880, temperatureCelsius: 20) }
        XCTAssertEqual(AirExchangeText.leftOutLines(result, readings: readings), [
            "A stretch when someone sat close to the sensor was left out.",
            "A stretch when the sensor was outdoors was left out. It read about 420 ppm outside, a good sign it reads true.",
        ])
    }

    func testThePlacementAdviceIsOneLineEach() {
        let check = MonitorPlacementCheck(heightAboveFloorMeters: 0.6, nearestSeatOrBedMeters: 0.3, nearestWindowOrDoorMeters: 2, nearestSupplyVentMeters: nil,
                                          verdict: .advice([.fartherFromSeatOrBed, .raiseToHeadHeight]), monitorNearPeople: true)
        XCTAssertEqual(AirExchangeText.placementLines(check), [
            "Move the sensor at least 1 m from where people sit or sleep, so their breath doesn't reach it first.",
            "Put the sensor at head height or a little above (about 1.1 to 2.2 m), so it reads the air people breathe.",
        ])
        var fine = check
        fine.verdict = .fine
        XCTAssertEqual(AirExchangeText.placementLines(fine), [])
        XCTAssertEqual(AirExchangeText.placementLines(nil), [])
    }

    func testDiagnosticsHoldTheReasonsAndTheCAiMIRAComparison() throws {
        var result = answer(rate: 0.3, quality: .rough, background: 880, incoming: .houseAir)
        result.reasons = [.smallExcess]
        let caimira = try JSONDecoder().decode(CO2SessionAir.Estimate.self, from: Data(#"""
        {"volumeCubicMeters":40,"airChangesPerHour":[0.05],"litersPerSecond":[0.6],"exhalationRate":0.55,"rootMeanSquarePPM":18,
         "readingsUsed":200,"fitsTheReadings":false,"exposedPeople":1,"modelVersion":"CAiMIRA 4.19.0"}
        """#.utf8))
        let rows = AirExchangeText.diagnosticsRows(result, caimira: caimira)
        XCTAssertTrue(rows.contains { $0.label == "Reasons" && $0.value == "smallExcess" })
        XCTAssertTrue(rows.contains { $0.label == "CAiMIRA rate" && $0.value == "0.05" })
        XCTAssertTrue(rows.contains { $0.label == "CAiMIRA fits the readings" && $0.value == "no" })
        XCTAssertTrue(AirExchangeText.recorderLine(result, caimira: caimira).contains("quality=rough"))
    }
}
