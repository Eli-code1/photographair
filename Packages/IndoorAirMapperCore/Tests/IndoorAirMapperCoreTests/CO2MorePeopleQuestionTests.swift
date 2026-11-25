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

    // MARK: The finished reading's answer

    private let sensor = "Aranet4 12345"

    /// The visit's readings as a reading's minutes, the reading started 40 minutes before the people came and `run`
    /// minutes long.
    private func minutes(_ readings: [AirExchangeReading], run: Int = 300) -> [CO2SessionMinute] {
        let start = t0.addingTimeInterval(-40 * 60)
        let made = readings.filter { $0.time < start.addingTimeInterval(Double(run) * 60) }.map { reading in
            CO2Reading(time: reading.time, co2PPM: reading.ppm.map { Int($0) }, temperatureCelsius: 21 + Double(Int(reading.time.timeIntervalSince(start) / 60) % 2) * 0.1,
                       humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .history)
        }
        return CO2SessionRules.minutes(start: start, stop: start.addingTimeInterval(Double(run) * 60), sensorID: sensor, readings: made)
    }

    private func session(run: Int = 300) -> CO2Session {
        let start = t0.addingTimeInterval(-40 * 60)
        var made = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil),
                              notes: "", sensorIntervalSeconds: 60)
        made.stoppedAt = start.addingTimeInterval(Double(run) * 60)
        made.logReadAt = made.stoppedAt
        return made
    }

    /// The form: `named` at the start of the reading, nobody from `leftAt` minutes after the people came.
    private func form(named: Int, leftAt: Int) -> CO2SessionAir {
        CO2SessionAir(peopleChanges: [.init(at: t0.addingTimeInterval(-40 * 60), people: named), .init(at: t0.addingTimeInterval(Double(leftAt) * 60), people: 0)])
    }

    func testTheAnswerAsksInsteadOfGivingNothing() throws {
        let readings = visit(people: 20, occupiedMinutes: 50, volume: 200, ach: 3)
        let asked = CO2AirExchange.result(session: session(), minutes: minutes(readings), air: form(named: 1, leftAt: 50), volumeCubicMeters: 200, placement: nil)
        XCTAssertFalse(asked.hasRate, "nothing is guessed")
        XCTAssertEqual(asked.reasons.first, .morePeopleLikely)
        XCTAssertEqual(AirExchangeText.whyNoRate(asked), AirExchangeText.morePeopleLine)
        let answered = CO2AirExchange.result(session: session(), minutes: minutes(readings), air: form(named: 20, leftAt: 50), volumeCubicMeters: 200, placement: nil)
        XCTAssertEqual(try XCTUnwrap(answered.ratePerHour), 3.07, accuracy: 0.05)
        XCTAssertFalse(answered.reasons.contains(.morePeopleLikely))
    }

    /// Review 2, M1: the question is the finished reading's, for its chosen fall. The method on one fall never asks,
    /// so the running look (which reads each fall with one person) keeps the look it gave before.
    func testTheMethodOnOneFallNeverAsks() {
        let readings = visit(people: 20, occupiedMinutes: 50, volume: 200, ach: 3)
        let one = AirExchangeMethod.estimate(readings: readings, emptyFrom: t0.addingTimeInterval(50 * 60), emptyUntil: nil, room: room(200, named: 1))
        XCTAssertFalse(one.hasRate)
        XCTAssertFalse(one.reasons.contains(.morePeopleLikely), "\(one.reasons)")
    }

    /// Review 2, M1: a class of 15 in a room at 3 air changes, the reading still running 75 minutes after they left.
    /// CO2 is visibly falling, so the running page says the fall is under way, never that CO2 hasn't fallen in an
    /// empty room yet.
    func testARunningReadingAfterAClassLeftStillSaysTheFallIsUnderWay() {
        let readings = visit(people: 15, occupiedMinutes: 50, volume: 200, ach: 3)
        let running = minutes(readings, run: 40 + 50 + 75)
        let assessment = CO2ReadingCoach.assess(minutes: running, volumeCubicMeters: 200)
        XCTAssertEqual(assessment.look, .fallUnderWay, "\(String(describing: assessment.reason))")
        XCTAssertNotEqual(assessment.reason, .morePeopleLikely)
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

    // MARK: Review 2, M2: only a climb the people named couldn't make, and only beside the fall

    /// One person at a desk beside the sensor for 30 minutes in a 40 m3 office at 2 air changes an hour, correctly
    /// named: their breath lifts the sensor about 200 ppm within a minute while the room's own level climbs about 150
    /// ppm over the half hour. The review worked it by hand.
    private func deskVisit() -> [AirExchangeReading] {
        var excess = 0.0
        let perPerson = 0.0053e-3 * 60 / 40 * 1e6
        return (-40..<260).map { minute in
            let there = minute >= 0 && minute < 30
            excess += (there ? perPerson : 0) - 2.0 / 60 * excess
            let plume = there ? 200.0 : 0
            return AirExchangeReading(time: t0.addingTimeInterval(Double(minute) * 60), ppm: (420 + excess + plume + sin(Double(minute) * 1.7) * 3).rounded(), temperatureCelsius: 21)
        }
    }

    func testOnePersonAtADeskBesideTheSensorIsNoQuestion() {
        let readings = deskVisit()
        let named = room(40, named: 1)
        XCTAssertTrue(AirExchangeScreening.setAsides(readings, room: named).contains { $0.reason == .breathNearMonitor },
                      "the plume is set aside as breath, so the question is really being judged")
        XCTAssertFalse(AirExchangeScreening.morePeopleLikely(readings, room: named))
        let result = CO2AirExchange.result(session: session(), minutes: minutes(readings), air: form(named: 1, leftAt: 30), volumeCubicMeters: 40, placement: nil)
        XCTAssertFalse(result.reasons.contains(.morePeopleLikely), "\(result.reasons)")
    }

    /// An unmarked meeting of 20 in the morning, then one person for half an hour in the afternoon and a short fall
    /// after they leave, the only departure on the form. The meeting says nothing about the afternoon's fall.
    func testAMorningMeetingDoesNotAskAboutAnUnrelatedAfternoonFall() {
        var excess = 0.0
        let perPerson = 0.0053e-3 * 60 / 200 * 1e6
        let readings = (-40..<320).map { minute -> AirExchangeReading in
            let people = minute >= 0 && minute < 50 ? 20.0 : (minute >= 240 && minute < 270 ? 1 : 0)
            excess += people * perPerson - 3.0 / 60 * excess
            return AirExchangeReading(time: t0.addingTimeInterval(Double(minute) * 60), ppm: (420 + excess + sin(Double(minute) * 1.7) * 3).rounded(), temperatureCelsius: 21)
        }
        XCTAssertTrue(AirExchangeScreening.morePeopleLikely(readings, room: room(200, named: 1)), "the meeting alone would ask")
        let result = CO2AirExchange.result(session: session(run: 360), minutes: minutes(readings, run: 360), air: form(named: 1, leftAt: 270), volumeCubicMeters: 200, placement: nil)
        XCTAssertFalse(result.hasRate)
        XCTAssertFalse(result.reasons.contains(.morePeopleLikely), "\(result.reasons)")
    }

    // MARK: Review 2, M3: opening a reading's page never works it out again by itself

    private func savedAnswer(named: Int) -> CO2SessionAir {
        let readings = visit(people: 20, occupiedMinutes: 50, volume: 200, ach: 3)
        var air = form(named: named, leftAt: 50)
        air.exchange = CO2AirExchange.result(session: session(), minutes: minutes(readings), air: air, volumeCubicMeters: 200, placement: nil)
        return air
    }

    func testOpeningAReadingThatAsksWithThreeNamedWorksNothingOut() {
        let saved = savedAnswer(named: 3)
        XCTAssertTrue(saved.asksAboutPeople, "\(saved.exchange?.reasons ?? [])")
        let opened = CO2AirForm(saved: saved, prefilledAirChanges: [])
        XCTAssertEqual(opened.peopleAtStart, 3)
        XCTAssertFalse(opened.reworksForPeople(saved: saved), "the form as loaded is the saved count")
        var changed = opened
        changed.peopleAtStart = 20
        XCTAssertTrue(changed.reworksForPeople(saved: saved), "a new count works it out again")
        changed.peopleAtStart = 3
        XCTAssertFalse(changed.reworksForPeople(saved: saved), "a tap back to the saved count does nothing")
    }

    func testOnlyAnAnswerThatAsksWorksOutAgainByItself() {
        let saved = savedAnswer(named: 20)
        XCTAssertFalse(saved.asksAboutPeople)
        var changed = CO2AirForm(saved: saved, prefilledAirChanges: [])
        changed.peopleAtStart = 25
        XCTAssertFalse(changed.reworksForPeople(saved: saved), "that waits for Work Out, as before")
        XCTAssertFalse(CO2AirForm().reworksForPeople(saved: nil))
    }

    /// The fall's question still asks above a rough answer the person used (`fallAnswer`).
    func testAUsedRoughAnswerStillAsksFromItsFall() throws {
        var saved = savedAnswer(named: 1)
        let fall = try XCTUnwrap(saved.exchange)
        var rise = AirExchangeResult.nothing(reason: .fromARise, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 0)
        rise.quality = .rough
        rise.ratePerHour = 2.5
        rise.rateRange = 2...3
        rise.method = .riseAfterPeopleCame
        saved.exchange = rise
        saved.fallAnswer = fall
        saved.roughAnswerUsed = true
        XCTAssertTrue(saved.usesRoughAnswer)
        XCTAssertTrue(saved.asksAboutPeople)
    }

    func testTheQuestionIsACalmMessageWithAKind() {
        XCTAssertEqual(AppMessage.roomCO2MorePeople.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.roomCO2MorePeople.texts, [AirExchangeText.morePeopleLine])
        XCTAssertTrue(AirExchangeText.morePeopleLine.hasPrefix("Were more people in the room?"))
        XCTAssertFalse(AirExchangeText.morePeopleLine.contains("\u{2014}"))
    }
}
