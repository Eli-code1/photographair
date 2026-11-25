import XCTest
@testable import IndoorAirMapperCore

/// Audit SENS-2, the owner's choice "Ask about people": when the CO2 rose far faster than the people named could make
/// it rise, the whole visit was set aside as breath near the sensor and no answer came. Now the page asks "Were more
/// people in the room?" with the people count. Nothing is guessed. The made-up rooms of the task 93 report.
final class CO2MorePeopleQuestionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func visit(people: Int, occupiedMinutes: Int, volume: Double, ach: Double) -> [AirExchangeReading] {
        var excess = 0.0
        let perPerson = 0.0053e-3 * 60 / volume * 1e6
        return (-40..<260).map { minute in
            let n = (minute >= 0 && minute < occupiedMinutes) ? Double(people) : 0
            excess += n * perPerson - ach / 60 * excess
            return AirExchangeReading(time: t0.addingTimeInterval(Double(minute) * 60), ppm: (420 + excess + sin(Double(minute) * 1.7) * 3).rounded(), temperatureCelsius: 21)
        }
    }

    private func room(_ volume: Double, named: Int) -> AirExchangeScreening.Room {
        AirExchangeScreening.Room(volumeCubicMeters: volume, people: named, monitorNearPeople: false)
    }

    func testAVisitOfTwentyWithOneNamedAsksAboutPeople() {
        let readings = visit(people: 20, occupiedMinutes: 50, volume: 200, ach: 3)
        XCTAssertTrue(AirExchangeScreening.morePeopleLikely(readings, room: room(200, named: 1)))
        XCTAssertFalse(AirExchangeScreening.morePeopleLikely(readings, room: room(200, named: 20)), "the right count asks nothing")
        let ten = visit(people: 10, occupiedMinutes: 40, volume: 150, ach: 2)
        XCTAssertTrue(AirExchangeScreening.morePeopleLikely(ten, room: room(150, named: 1)))
    }

    func testTheAnswerAsksInsteadOfGivingNothing() {
        let readings = visit(people: 20, occupiedMinutes: 50, volume: 200, ach: 3)
        let emptied = t0.addingTimeInterval(50 * 60)
        let asked = AirExchangeMethod.estimate(readings: readings, emptyFrom: emptied, emptyUntil: nil, room: room(200, named: 1))
        XCTAssertFalse(asked.hasRate, "nothing is guessed")
        XCTAssertEqual(asked.reasons.first, .morePeopleLikely)
        XCTAssertEqual(AirExchangeText.whyNoRate(asked), AirExchangeText.morePeopleLine)
        let answered = AirExchangeMethod.estimate(readings: readings, emptyFrom: emptied, emptyUntil: nil, room: room(200, named: 20))
        XCTAssertEqual(try XCTUnwrap(answered.ratePerHour), 3.07, accuracy: 0.05)
    }

    /// A real plume near the sensor (up 15 ppm a minute for 9 minutes, back down over 20) is breath, not people.
    func testABreathPlumeIsNotAQuestionAboutPeople() {
        var synthetic = AirExchangeSyntheticReadings(seed: 3)
        let readings = synthetic.readings(minutes: 300) { minute in
            switch minute {
            case 120..<129: return 880 + 15 * (minute - 120)
            case 129..<149: return 1_015 - 135 * (minute - 129) / 20
            default: return 880
            }
        }
        XCTAssertFalse(AirExchangeScreening.morePeopleLikely(readings, room: AirExchangeScreening.Room(volumeCubicMeters: 40, people: 1, monitorNearPeople: false)))
    }

    func testTheQuestionIsACalmMessageWithAKind() {
        XCTAssertEqual(AppMessage.roomCO2MorePeople.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.roomCO2MorePeople.texts, [AirExchangeText.morePeopleLine])
        XCTAssertTrue(AirExchangeText.morePeopleLine.hasPrefix("Were more people in the room?"))
        XCTAssertFalse(AirExchangeText.morePeopleLine.contains("\u{2014}"))
    }
}
