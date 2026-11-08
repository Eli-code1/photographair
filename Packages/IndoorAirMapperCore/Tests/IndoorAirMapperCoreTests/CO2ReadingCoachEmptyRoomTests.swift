import XCTest
@testable import IndoorAirMapperCore

/// Build 84 (the owner, 2026-11-07: "So please then SAY THAT before I let a reading stop"): while a reading runs,
/// "enough" is whether the free-background method would give a rate, not the older swing rule. A room that stayed
/// occupied all night drifts, and its drift can't separate the rate from the incoming air's CO2, so the page and the
/// Stop warning say to leave the room for a while. Every curve here is made up; no number is taken from a real room.
final class CO2ReadingCoachEmptyRoomTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15 08:00 UTC
    private let utc = TimeZone(identifier: "UTC")!
    private let sensor = "Aranet4 12345"
    private let volume = 30.0

    private func session() -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "", sensorIntervalSeconds: 60)
    }

    /// A small wobble that repeats, as a real sensor's readings have, and a temperature that never sits still, so
    /// no run of readings looks stuck.
    private func wobble(_ minute: Int) -> Double { [0, 6, -4, 7, -6, 3, -2, 5, -7, 1, -3][minute % 11] }

    private func minutes(run: Int, ppm: (Int) -> Double) -> [CO2SessionMinute] {
        let readings = (0..<run).map { minute in
            CO2Reading(time: start.addingTimeInterval(Double(minute) * 60), co2PPM: Int((ppm(minute) + wobble(minute)).rounded()),
                       temperatureCelsius: 21 + Double(minute % 3) * 0.1, humidityPercent: 45, pressureHPa: 1005, sensorID: sensor, source: .history)
        }
        return CO2SessionRules.minutes(start: start, stop: start.addingTimeInterval(Double(run) * 60), sensorID: sensor, readings: readings)
    }

    /// One sleeper all night: CO2 drifts slowly down and back up as the night's air changes, 110 ppm top to bottom.
    private func occupied(_ minute: Int) -> Double {
        945 + 55 * cos(2 * Double.pi * Double(minute) / (10.5 * 60))
    }

    private let nightMinutes = 12 * 60

    /// The same night, then the sleeper leaves and the room empties for 2 hours: CO2 falls toward the house's air at
    /// one air change an hour.
    private func occupiedThenEmptied(_ minute: Int) -> Double {
        guard minute >= nightMinutes else { return occupied(minute) }
        let level = occupied(nightMinutes)
        let hours = Double(minute - nightMinutes) / 60
        return 600 + (level - 600) * exp(-1.0 * hours)
    }

    // MARK: The occupied night

    func testAnOccupiedNightThatDriftsIsNotEnoughThoughTheOlderRuleSaidItWas() {
        let night = minutes(run: nightMinutes, ppm: occupied)
        XCTAssertNil(CO2AirRules.whyNot(minutes: night, volumeCubicMeters: volume), "the older swing rule called this enough: the owner's bug")
        let assessment = CO2ReadingCoach.assess(minutes: night, volumeCubicMeters: volume)
        XCTAssertEqual(assessment.look, .needsEmptyRoom)
        XCTAssertNotNil(assessment.reason)
        XCTAssertNotEqual(CO2ReadingCoach.look(minutes: night, volumeCubicMeters: volume), .canTry)
    }

    func testTheOccupiedNightsStopWarningSaysToLeaveTheRoom() throws {
        let night = minutes(run: nightMinutes, ppm: occupied)
        let look = CO2ReadingCoach.look(minutes: night, volumeCubicMeters: volume)
        let warning = try XCTUnwrap(CO2StopWarning.make(session: session(), now: start.addingTimeInterval(Double(nightMinutes) * 60), look: look))
        XCTAssertEqual(warning.message, "CO2 hasn't fallen in an empty room yet, so the app can't work out the air exchange. Close the door and leave the room for about 2 hours with the sensor running, then stop.")
        XCTAssertEqual(warning.stopButton, "Stop Anyway")
    }

    func testTheOccupiedNightsNextStepsSayWhatToDo() {
        let night = minutes(run: nightMinutes, ppm: occupied)
        let look = CO2ReadingCoach.look(minutes: night, volumeCubicMeters: volume)
        let steps = CO2NextSteps.make(session: session(), now: start.addingTimeInterval(Double(nightMinutes) * 60), look: look, timeZone: utc)
        XCTAssertEqual(steps.lead, "CO2 hasn't fallen in an empty room yet, so the app can't work out the air exchange.")
        XCTAssertEqual(steps.steps, [
            "Leave the sensor where it is.",
            "Keep the door closed for the whole reading, so the room's air doesn't spread into the rest of the house.",
            "Leave the room for about 2 hours, and close the door behind you.",
            "When you stop, tap Everyone Left when the app asks what happened, or Add a Change in People, so the app knows when you left.",
            "Come back by Mon, Jan 18 at 8:00 AM to tap Stop.",
        ])
    }

    // MARK: The same night, then an emptied room

    func testTheNightWithTwoHoursOfAnEmptiedRoomAtTheEndIsEnough() {
        let run = nightMinutes + 120
        let emptied = minutes(run: run, ppm: occupiedThenEmptied)
        XCTAssertEqual(CO2ReadingCoach.look(minutes: emptied, volumeCubicMeters: volume), .canTry)
        XCTAssertNil(CO2StopWarning.make(session: session(), now: start.addingTimeInterval(Double(run) * 60), look: .canTry))
        let steps = CO2NextSteps.make(session: session(), now: start.addingTimeInterval(Double(run) * 60), look: .canTry, timeZone: utc)
        XCTAssertEqual(steps.lead, "If everyone had left when CO2 fell, there's enough for the air exchange.")
        XCTAssertTrue(steps.steps.contains("When you stop, tap Everyone Left when the app asks what happened, or Add a Change in People, so the app knows when you left."))
    }

    func testHalfAnHourAfterLeavingTheFallIsUnderWay() {
        let emptied = minutes(run: nightMinutes + 30, ppm: occupiedThenEmptied)
        let assessment = CO2ReadingCoach.assess(minutes: emptied, volumeCubicMeters: volume)
        XCTAssertEqual(assessment.look, .fallUnderWay)
        let warning = CO2StopWarning.make(session: session(), now: start.addingTimeInterval(Double(nightMinutes + 30) * 60), look: assessment.look)
        XCTAssertEqual(warning?.message, "CO2 is still falling. If everyone has left, keep the room empty for about 2 hours from when you left, then stop, so the app can work out the air exchange.")
        let steps = CO2NextSteps.make(session: session(), now: start.addingTimeInterval(Double(nightMinutes + 30) * 60), look: assessment.look, timeZone: utc)
        XCTAssertEqual(steps.lead, "CO2 is falling, so if everyone has left, the app needs about 2 hours of it to work out the air exchange.")
        XCTAssertEqual(steps.steps.prefix(4), [
            "Leave the sensor where it is.",
            "Keep the door closed for the whole reading, so the room's air doesn't spread into the rest of the house.",
            "Keep the room empty for about 2 hours from when you left.",
            "When you stop, tap Everyone Left when the app asks what happened, or Add a Change in People, so the app knows when you left.",
        ])
    }

    /// A window opened partway through the fall ends the emptied stretch there, as the form's row would.
    func testAnOpeningMarkedInsideTheFallEndsItsStretch() {
        let run = nightMinutes + 120
        let emptied = minutes(run: run, ppm: occupiedThenEmptied)
        let opened = start.addingTimeInterval(Double(nightMinutes + 40) * 60)
        XCTAssertNotEqual(CO2ReadingCoach.look(minutes: emptied, volumeCubicMeters: volume, airChangedAt: [opened]), .canTry)
    }

    /// N1 of the review: a slow room's fall needs more than the shortest 2 hours. Past them the words say "a little
    /// longer", not 2 hours again.
    func testASlowFallPastTwoHoursAsksForALittleLonger() throws {
        let left = 3 * 60, run = left + 150
        let slow = minutes(run: run) { minute in
            guard minute >= left else { return 1400 + Double(minute % 5) }
            return 600 + 800 * exp(-0.1 * Double(minute - left) / 60)
        }
        let assessment = CO2ReadingCoach.assess(minutes: slow, volumeCubicMeters: volume)
        XCTAssertEqual(assessment.look, .fallNeedsALittleLonger)
        let now = start.addingTimeInterval(Double(run) * 60)
        let steps = CO2NextSteps.make(session: session(), now: now, look: assessment.look, timeZone: utc)
        XCTAssertEqual(steps.lead, "CO2 is still falling slowly, so if everyone has left, the app needs a little more of it to work out the air exchange.")
        XCTAssertTrue(steps.steps.contains("Keep the room empty a little longer."), "\(steps.steps)")
        XCTAssertEqual(try XCTUnwrap(CO2StopWarning.make(session: session(), now: now, look: assessment.look)).message,
                       "CO2 is still falling slowly. If everyone has left, keep the room empty a little longer, then stop, so the app can work out the air exchange.")
    }

    // MARK: The page and the answer agree (B1, S1, S2 of the review)

    /// The finished reading, with the form filled in exactly as the steps say: Everyone Left on the fall the app asks
    /// about, the people at the start as the form has them.
    private func answer(_ minutes: [CO2SessionMinute], run: Int, everyoneLeft: Bool) -> AirExchangeResult {
        var finished = session()
        finished.stoppedAt = start.addingTimeInterval(Double(run) * 60)
        var form = CO2AirForm()
        if everyoneLeft, let fall = CO2ReadingCoach.fallToAsk(minutes: minutes, volumeCubicMeters: volume) {
            form.answer(.everyoneLeft, about: fall, at: finished.stoppedAt ?? start)
        }
        return CO2AirExchange.result(session: finished, minutes: minutes, air: form.air(startedAt: start), volumeCubicMeters: volume, placement: nil)
    }

    func testTheEmptiedNightsFormAnsweredAsTheStepsSayGivesTheRatePromised() throws {
        let run = nightMinutes + 120
        let emptied = minutes(run: run, ppm: occupiedThenEmptied)
        let assessment = CO2ReadingCoach.assess(minutes: emptied, volumeCubicMeters: volume)
        XCTAssertEqual(assessment.look, .canTry)
        let used = try XCTUnwrap(assessment.fall, "the look says which fall gave the rate")
        XCTAssertEqual(CO2ReadingCoach.fallToAsk(minutes: emptied, volumeCubicMeters: volume), used, "the form asks about that fall")
        XCTAssertGreaterThan(used.startedAt, start.addingTimeInterval(Double(nightMinutes - 60) * 60), "the emptied room (and the drift just before it), not the night's first fall")
        XCTAssertTrue(answer(emptied, run: run, everyoneLeft: true).hasRate)
    }

    func testTheOccupiedNightGivesNoRateWhateverTheFormSays() {
        let night = minutes(run: nightMinutes, ppm: occupied)
        XCTAssertNotEqual(CO2ReadingCoach.look(minutes: night, volumeCubicMeters: volume), .canTry)
        XCTAssertFalse(answer(night, run: nightMinutes, everyoneLeft: false).hasRate, "nobody left, nothing marked")
        XCTAssertFalse(answer(night, run: nightMinutes, everyoneLeft: true).hasRate, "even Everyone Left on the drift gives none, as the page said")
    }

    /// S1: leave for 2.5 hours, come back, and let it run overnight. The page said enough once the room had emptied;
    /// afterwards Everyone Left gives the rate, its stretch ending where CO2 rose again with no row to say so.
    func testLeavingThenComingBackStillGivesTheRatePromised() throws {
        let away = 4 * 60, back = away + 150, run = back + 8 * 60
        let night = minutes(run: run) { minute in
            if minute < away { return 900 + Double(minute % 5) }
            if minute < back { return 600 + 300 * exp(-1.0 * Double(minute - away) / 60) }
            let returned = 600 + 300 * exp(-1.0 * Double(back - away) / 60)
            return returned + 250 * (1 - exp(-Double(minute - back) / 90))
        }
        let assessment = CO2ReadingCoach.assess(minutes: night, volumeCubicMeters: volume)
        XCTAssertEqual(assessment.look, .canTry)
        let used = try XCTUnwrap(assessment.fall)
        XCTAssertEqual(CO2ReadingCoach.fallToAsk(minutes: night, volumeCubicMeters: volume), used)
        XCTAssertTrue(answer(night, run: run, everyoneLeft: true).hasRate)
        let comeBack = try XCTUnwrap(CO2FallFinder.comeBack(after: used.startedAt, minutes: night, room: AirExchangeScreening.Room(volumeCubicMeters: volume, people: 1, monitorNearPeople: false)))
        XCTAssertGreaterThan(comeBack, start.addingTimeInterval(Double(back - 15) * 60), "where the rise began")
        XCTAssertLessThan(comeBack, start.addingTimeInterval(Double(back + 15) * 60))
    }

    /// S2: the look screens the whole log once and reuses it, as the answer does; the method gives the same with it.
    func testTheMethodGivesTheSameWithTheScreeningDoneOnce() {
        let emptied = minutes(run: nightMinutes + 120, ppm: occupiedThenEmptied)
        let readings = CO2AirExchange.readings(emptied)
        let room = AirExchangeScreening.Room(volumeCubicMeters: volume, people: 1, monitorNearPeople: false)
        let from = start.addingTimeInterval(Double(nightMinutes) * 60)
        let screened = AirExchangeScreening.setAsides(readings, room: room)
        XCTAssertEqual(AirExchangeMethod.estimate(readings: readings, emptyFrom: from, emptyUntil: nil, room: room),
                       AirExchangeMethod.estimate(readings: readings, emptyFrom: from, emptyUntil: nil, room: room, screened: screened))
    }

    // MARK: The rest stays as it was

    func testNoRoomSizeAndAShortReadingStayAsTheyWere() {
        XCTAssertEqual(CO2ReadingCoach.look(minutes: minutes(run: nightMinutes, ppm: occupied), volumeCubicMeters: nil), .needsScan)
        XCTAssertEqual(CO2ReadingCoach.look(minutes: minutes(run: 20, ppm: occupied), volumeCubicMeters: volume), .tooSoon)
    }

    func testTheEmptyRoomHoursComeFromTheMethod() {
        let needed = (AirExchangeMethod.settleSkipMinutes + AirExchangeMethod.minimumFitMinutes) / 60
        XCTAssertEqual(CO2ReadingCoach.emptyRoomHours, Int(needed.rounded(.up)))
        XCTAssertEqual(CO2ReadingCoach.emptyRoomHours, 2)
    }

    // MARK: After the fact

    func testTheAfterwardLineForTooLittleChangeSaysWhatToDoNextTime() {
        var none = AirExchangeResult.nothing(reason: .tooLittleChange, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        none.reasons = [.tooLittleChange]
        XCTAssertEqual(AirExchangeText.whyNoRate(none), "CO2 fell by less than 100 ppm. Next time, close the door and leave the room for about 2 hours with the sensor running, and mark when you left.")
        var noFall = none
        noFall.reasons = [.noFallReadings]
        XCTAssertEqual(AirExchangeText.whyNoRate(noFall), "Mark when people left the room. If nobody left, next time close the door and leave the room for about 2 hours with the sensor running.")
    }

    // MARK: The words

    func testTheNewTextsAreInTheWordChecksWithKinds() {
        for text in [CO2SessionText.coachNeedsEmptyRoom, CO2SessionText.coachFallUnderWay] {
            XCTAssertTrue(AppMessage.roomCO2BarelyMoved.texts.contains(text), text)
            XCTAssertTrue(CO2SessionText.allTexts.contains(text), text)
        }
        XCTAssertEqual(AppMessage.roomCO2BarelyMoved.kind, .shouldKnow)
        for text in [CO2SessionText.nextKeepTheDoorClosed, CO2SessionText.nextLeaveTheRoom, CO2SessionText.nextKeepItEmpty, CO2SessionText.nextMarkWhenYouLeft] {
            XCTAssertTrue(AppMessage.roomCO2Page.texts.contains(text), text)
        }
        XCTAssertTrue(CO2StopWarning.allTexts.contains(CO2SessionText.stopWarnNeedsEmptyRoom))
        XCTAssertTrue(CO2StopWarning.allTexts.contains(CO2SessionText.stopWarnFallUnderWay))
    }

    // MARK: Speed

    /// The page looks every minute while a reading runs. Measured here on a 3.5 day reading, the longest one can be.
    func testALookOnTheLongestReadingIsQuick() {
        let longest = minutes(run: CO2LogLimit.capacityReadings) { self.occupied($0) }
        let began = Date()
        _ = CO2ReadingCoach.assess(minutes: longest, volumeCubicMeters: volume)
        let seconds = Date().timeIntervalSince(began)
        print("CO2ReadingCoach.assess on \(longest.count) minutes took \(String(format: "%.3f", seconds)) s")
        XCTAssertLessThan(seconds, 5, "a generous bound for a debug build: a big slowdown fails")
        let night = minutes(run: nightMinutes + 120, ppm: occupiedThenEmptied)
        let nightBegan = Date()
        _ = CO2ReadingCoach.assess(minutes: night, volumeCubicMeters: volume)
        print("CO2ReadingCoach.assess on \(night.count) minutes took \(String(format: "%.3f", Date().timeIntervalSince(nightBegan))) s")
        // The page's next look a minute later: the ended falls come from memory.
        var memory = CO2ReadingCoach.Memory()
        let first = CO2ReadingCoach.assess(minutes: longest, volumeCubicMeters: volume, airChangedAt: [], monitorNearPeople: false, memory: &memory)
        let again = Date()
        let second = CO2ReadingCoach.assess(minutes: longest, volumeCubicMeters: volume, airChangedAt: [], monitorNearPeople: false, memory: &memory)
        print("CO2ReadingCoach.assess again on \(longest.count) minutes with memory took \(String(format: "%.3f", Date().timeIntervalSince(again))) s")
        XCTAssertEqual(first, second, "the memory changes nothing but the time")
        XCTAssertEqual(first, CO2ReadingCoach.assess(minutes: longest, volumeCubicMeters: volume))
    }
}
