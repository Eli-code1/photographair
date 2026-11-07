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

    func testASmallWobbleAboveTheBottomIsNotPeopleComingBack() {
        // A fall to 600, then a slow 40 ppm wander up and down: more than the sensor's error at a moment, not a return.
        let built = minutes(run: 360) { minute in
            let fall = 600 + 500 * exp(-1.0 * Double(minute) / 60)
            let wander = minute > 200 ? 40 * sin(Double.pi * Double(minute - 200) / 120) : 0
            return Int(fall + max(wander, 0)) + minute % 3
        }
        XCTAssertNil(CO2FallFinder.comeBack(after: at(0), minutes: built, room: AirExchangeScreening.Room(volumeCubicMeters: 30, people: 1, monitorNearPeople: false)))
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
}
