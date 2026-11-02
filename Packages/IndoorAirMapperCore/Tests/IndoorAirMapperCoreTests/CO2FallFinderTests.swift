import XCTest
@testable import IndoorAirMapperCore

/// The question after a finished reading: a fall the CO2 already shows, and what the person says it was.
final class CO2FallFinderTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15 08:00 UTC, a Friday
    private let utc = TimeZone(identifier: "UTC")!
    private let sensor = "Aranet4 12345"

    private func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }

    /// Every minute of the run with its own reading and nothing flagged: the rules of the finder alone.
    private func minutes(run: Int, ppm: (Int) -> Int?) -> [CO2SessionMinute] {
        (0..<run).map { minute in
            let reading = ppm(minute).map {
                CO2Reading(time: at(Double(minute)), co2PPM: $0, temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .history)
            }
            return CO2SessionMinute(index: minute, start: at(Double(minute)), reading: reading, flags: [])
        }
    }

    /// Flat at `high` to `from`, then a decay toward `outdoor`.
    private func decay(_ minute: Int, high: Double = 1200, from: Int = 30, outdoor: Double = 450, overMinutes: Double = 25) -> Int {
        guard minute >= from else { return Int(high) + minute % 3 }
        return Int(outdoor + (high - outdoor) * exp(-Double(minute - from) / overMinutes)) + minute % 3
    }

    // MARK: What counts as a fall

    func testAClearFallIsFoundFromItsFirstMinute() throws {
        let fall = try XCTUnwrap(CO2FallFinder.firstFall(minutes: minutes(run: 90) { decay($0) }))
        XCTAssertEqual(fall.startedAt.timeIntervalSince(at(30)) / 60, 0, accuracy: 3, "the fall's first minute, not its middle")
        XCTAssertGreaterThan(fall.endedAt, at(60))
        XCTAssertGreaterThanOrEqual(fall.fromPPM - fall.toPPM, CO2AirRules.minimumSwingPPM)
        XCTAssertEqual(fall.fromPPM, 1200, accuracy: 5)
    }

    func testAFallAfterARiseStartsWhereTheRiseEnded() throws {
        // People in, then out: the top is the turn.
        let fall = try XCTUnwrap(CO2FallFinder.firstFall(minutes: minutes(run: 90) { minute in
            minute < 40 ? 600 + minute * 15 : 1185 - (minute - 40) * 10
        }))
        XCTAssertEqual(fall.startedAt.timeIntervalSince(at(40)) / 60, 0, accuracy: 3)
    }

    func testAFlatReadingHasNoFall() {
        XCTAssertNil(CO2FallFinder.firstFall(minutes: minutes(run: 180) { 800 + $0 % 4 * 3 }))
    }

    func testSensorNoiseHasNoFall() {
        var generator = Caimira.SeededGenerator(seed: 7)
        let noisy = minutes(run: 600) { _ in 800 + Int.random(in: -25...25, using: &generator) }
        XCTAssertNil(CO2FallFinder.firstFall(minutes: noisy))
    }

    func testOneDipIsNotAFall() {
        XCTAssertNil(CO2FallFinder.firstFall(minutes: minutes(run: 90) { $0 == 40 ? 400 : 1000 + $0 % 3 }))
    }

    func testAFewOddReadingsAreNotAFall() {
        XCTAssertNil(CO2FallFinder.firstFall(minutes: minutes(run: 90) { (40..<43).contains($0) ? 400 : 1000 + $0 % 3 }))
    }

    func testAFallTooSmallToTellIsNotAFall() {
        XCTAssertNil(CO2FallFinder.firstFall(minutes: minutes(run: 90) { minute in
            minute < 30 ? 800 : max(800 - (minute - 30) * 3, 720)
        }))
    }

    func testADropAllAtOnceIsNotASustainedFall() {
        // A step on the running median: a sensor carried somewhere else, not air leaving a room.
        XCTAssertNil(CO2FallFinder.firstFall(minutes: minutes(run: 90) { $0 < 45 ? 1000 + $0 % 3 : 700 + $0 % 3 }))
    }

    func testAJumpAcrossAStretchWithNoReadingsIsNotAFall() {
        XCTAssertNil(CO2FallFinder.firstFall(minutes: minutes(run: 120) { minute in
            if (40..<80).contains(minute) { return nil }
            return minute < 40 ? 1200 + minute % 3 : 700 + minute % 3
        }))
    }

    func testMinutesLeftOutDoNotCount() {
        var readings = minutes(run: 120) { decay($0, from: 60) }
        // Everything from the fall on is flagged, so only the flat part is kept.
        for index in 60..<120 { readings[index].flags = [.moved] }
        XCTAssertNil(CO2FallFinder.firstFall(minutes: readings))
    }

    func testAFallAlreadyUnderWayAtTheFirstReadingWasNotSeenToStart() {
        XCTAssertNil(CO2FallFinder.firstFall(minutes: minutes(run: 90) { 450 + Int(900 * exp(-Double($0) / 25)) }), "the words say it started falling, and nobody saw that")
    }

    func testAFallSeenToStartIsFoundAfterOneAlreadyUnderWay() throws {
        let fall = try XCTUnwrap(CO2FallFinder.firstFall(minutes: minutes(run: 180) { minute in
            if minute < 60 { return 500 + Int(900 * exp(-Double(minute) / 15)) }
            if minute < 90 { return 500 + (minute - 60) * 20 }
            return 1080 - (minute - 90) * 5
        })).startedAt
        // A slow fall, 5 ppm a minute, is named a few minutes late: the wobble and the median's own corner.
        XCTAssertEqual(fall.timeIntervalSince(at(90)) / 60, 0, accuracy: 5)
    }

    func testAPauseInsideAFallIsOneFall() throws {
        // Within the sensor's stated error the fall hasn't ended.
        let falls = CO2FallFinder.falls(minutes: minutes(run: 90) { minute in
            switch minute {
            case ..<30: return 1200
            case ..<50: return 1200 - (minute - 30) * 10
            case ..<56: return 1000 + (minute - 50) * 2
            default: return 1012 - (minute - 56) * 10
            }
        })
        XCTAssertEqual(falls.count, 1)
    }

    func testTwoFallsWithARiseBetweenAreTwoAndTheFirstIsTheOne() throws {
        let readings = minutes(run: 150) { minute in
            switch minute {
            case ..<30: return 1200
            case ..<50: return 1200 - (minute - 30) * 15
            case ..<80: return 900 + (minute - 50) * 10
            case ..<100: return 1200 - (minute - 80) * 15
            default: return 900
            }
        }
        let falls = CO2FallFinder.falls(minutes: readings)
        XCTAssertEqual(falls.count, 2)
        XCTAssertEqual(CO2FallFinder.firstFall(minutes: readings), falls.first)
    }

    func testTheTimeIsAWholeSecondSoItSurvivesTheFile() throws {
        var readings = minutes(run: 90) { decay($0) }
        for index in readings.indices { readings[index].reading?.time = at(Double(index)).addingTimeInterval(0.4) }
        let fall = try XCTUnwrap(CO2FallFinder.firstFall(minutes: readings))
        XCTAssertEqual(fall.startedAt.timeIntervalSince1970, fall.startedAt.timeIntervalSince1970.rounded(.down))
    }

    // MARK: When the form asks

    private func aFall() throws -> CO2Fall {
        try XCTUnwrap(CO2FallFinder.firstFall(minutes: minutes(run: 90) { decay($0) }))
    }

    func testTheFormAsksWhenNothingIsEnteredNearby() throws {
        let fall = try aFall()
        XCTAssertEqual(CO2AirForm().fallToAsk(fall), fall)
        XCTAssertNil(CO2AirForm().fallToAsk(nil))
    }

    func testARowNearTheTimeAlreadySaysIt() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.peopleRows = [.init(at: fall.startedAt.addingTimeInterval(-120), people: 0)]
        XCTAssertNil(form.fallToAsk(fall), "a change in people nearby")
        form = CO2AirForm()
        form.airRows = [.init(at: fall.startedAt.addingTimeInterval(120))]
        XCTAssertNil(form.fallToAsk(fall), "a window, door or fan nearby")
        form = CO2AirForm()
        form.airRows = [.init(at: fall.startedAt.addingTimeInterval(15 * 60))]
        XCTAssertNil(form.fallToAsk(fall), "inside the fall")
        form = CO2AirForm()
        form.airRows = [.init(at: fall.startedAt.addingTimeInterval(-20 * 60))]
        XCTAssertEqual(form.fallToAsk(fall), fall, "long before it says nothing about it")
    }

    func testEveryoneLeftAddsANormalRowAtThatTime() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.answer(.everyoneLeft, about: fall, at: at(100))
        XCTAssertEqual(form.peopleRows.map(\.at), [fall.startedAt])
        XCTAssertEqual(form.peopleRows.map(\.people), [0])
        XCTAssertTrue(form.airRows.isEmpty)
        XCTAssertNil(form.fallToAsk(fall))
        let record = try XCTUnwrap(form.air(startedAt: start).fallQuestion)
        XCTAssertEqual(record.answer, .everyoneLeft)
        XCTAssertEqual(record.suggestedAt, fall.startedAt)
        XCTAssertEqual(record.rowAt, fall.startedAt)
        XCTAssertEqual(record.answeredAt, at(100))
        XCTAssertEqual(record.fromPPM, fall.fromPPM)
        XCTAssertEqual(record.toPPM, fall.toPPM)
    }

    func testAWindowDoorOrFanAddsANormalAirRowAtThatTime() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.answer(.airChanged, about: fall, at: at(100))
        XCTAssertEqual(form.airRows.map(\.at), [fall.startedAt])
        XCTAssertTrue(form.peopleRows.isEmpty)
        XCTAssertEqual(form.air(startedAt: start).fallQuestion?.answer, .airChanged)
        XCTAssertEqual(form.air(startedAt: start).airChangedAt, [fall.startedAt])
    }

    func testNeitherAddsNothingAndStaysAway() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.answer(.neither, about: fall, at: at(100))
        XCTAssertTrue(form.peopleRows.isEmpty)
        XCTAssertTrue(form.airRows.isEmpty)
        XCTAssertNil(form.fallToAsk(fall))
        let record = try XCTUnwrap(form.fallQuestion)
        XCTAssertEqual(record.answer, .neither)
        XCTAssertNil(record.rowAt)
    }

    func testRemovingTheRowDoesNotAskAgainAndTheRecordSaysSo() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.answer(.everyoneLeft, about: fall, at: at(100))
        form.peopleRows.removeAll()
        XCTAssertNil(form.fallToAsk(fall), "never twice for the same fall")
        let record = try XCTUnwrap(form.air(startedAt: start).fallQuestion)
        XCTAssertEqual(record.suggestedAt, fall.startedAt, "what the app suggested stays")
        XCTAssertNil(record.rowAt, "and no row claims to be from it")
    }

    func testEditingTheTimeKeepsBothTimes() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.answer(.airChanged, about: fall, at: at(100))
        form.airRows[0].at = at(33)
        let record = try XCTUnwrap(form.air(startedAt: start).fallQuestion)
        XCTAssertEqual(record.suggestedAt, fall.startedAt)
        XCTAssertEqual(record.rowAt, at(33))
        XCTAssertEqual(record.answer, .airChanged)
    }

    func testAnEarlierRowTheAnswerDidNotAddIsLeftOutOfTheRecord() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.peopleRows = [.init(at: at(5), people: 3)]
        form.answer(.everyoneLeft, about: fall, at: at(100))
        form.peopleRows.removeAll { $0.at == fall.startedAt }
        XCTAssertNil(form.air(startedAt: start).fallQuestion?.rowAt)
        XCTAssertEqual(form.peopleRows.count, 1)
    }

    // MARK: Saved

    func testAnAnswerBeforeAnythingWasWorkedOutComesBackWithItsRowAndThePrefill() throws {
        let fall = try aFall()
        var form = CO2AirForm(saved: nil, prefilledAirChanges: [at(5)])
        form.answer(.everyoneLeft, about: fall, at: at(100))
        // What the page saves: the record, nothing that looks like Work out was tapped.
        let saved = CO2SessionAir.answered(form.fallQuestion, to: nil)
        XCTAssertEqual(saved.peopleChanges, [], "the people haven't been through the fit")
        XCTAssertTrue(CO2AirForm.needsPrefill(saved: saved))
        let back = CO2AirForm(saved: saved, prefilledAirChanges: [at(5)])
        XCTAssertEqual(back.peopleAtStart, 1)
        XCTAssertEqual(back.peopleRows.map(\.at), [fall.startedAt])
        XCTAssertEqual(back.peopleRows.map(\.people), [0])
        XCTAssertEqual(back.airRows.map(\.at), [at(5)])
        XCTAssertNil(back.fallToAsk(fall))
        XCTAssertFalse(back.differs(from: saved, startedAt: start), "nothing was worked out, so nothing is out of date")
    }

    func testNeitherComesBackAndStaysAway() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.answer(.neither, about: fall, at: at(100))
        let back = CO2AirForm(saved: CO2SessionAir.answered(form.fallQuestion, to: nil), prefilledAirChanges: [])
        XCTAssertNil(back.fallToAsk(fall))
        XCTAssertTrue(back.peopleRows.isEmpty)
    }

    func testAnAnswerAfterAWorkedOutFormLeavesWhatTheNumberCameFromAndShowsTheRowAsAChange() throws {
        let fall = try aFall()
        let workedOut = CO2SessionAir(peopleChanges: [.init(at: start, people: 4)], airChangedAt: [at(10)], airCleanerRunning: true)
        var form = CO2AirForm(saved: workedOut, prefilledAirChanges: [])
        form.answer(.everyoneLeft, about: fall, at: at(100))
        let saved = CO2SessionAir.answered(form.fallQuestion, to: workedOut)
        XCTAssertEqual(saved.peopleChanges, workedOut.peopleChanges, "the number still says what it came from")
        XCTAssertEqual(saved.airChangedAt, workedOut.airChangedAt)
        XCTAssertEqual(saved.airCleanerRunning, true)
        XCTAssertFalse(CO2AirForm.needsPrefill(saved: saved))
        let back = CO2AirForm(saved: saved, prefilledAirChanges: [])
        XCTAssertEqual(back.peopleAtStart, 4)
        XCTAssertEqual(back.peopleRows.map(\.at), [fall.startedAt], "the row isn't lost")
        XCTAssertTrue(back.differs(from: saved, startedAt: start), "the screen says to work it out again")
    }

    func testAFormWorkedOutAfterTheAnswerKnowsItsRowWhenItComesBack() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.answer(.everyoneLeft, about: fall, at: at(100))
        form.peopleRows.append(.init(at: at(70), people: 2))
        let worked = form.air(startedAt: start)
        var back = CO2AirForm(saved: try JSONCoding.decoder().decode(CO2SessionAir.self, from: JSONCoding.encoder().encode(worked)), prefilledAirChanges: [])
        XCTAssertEqual(back.peopleRows.count, 2, "not added a second time")
        XCTAssertFalse(back.differs(from: worked, startedAt: start))
        // It's still the row of the answer, so moving it moves the record.
        back.peopleRows[0].at = at(35)
        XCTAssertEqual(back.air(startedAt: start).fallQuestion?.rowAt, at(35))
        back.peopleRows.remove(at: 0)
        XCTAssertNil(back.air(startedAt: start).fallQuestion?.rowAt)
    }

    func testARowRemovedAndWorkedOutStaysRemoved() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.answer(.airChanged, about: fall, at: at(100))
        form.airRows.removeAll()
        let back = CO2AirForm(saved: form.air(startedAt: start), prefilledAirChanges: [])
        XCTAssertTrue(back.airRows.isEmpty)
        XCTAssertNil(back.fallToAsk(fall))
        XCTAssertEqual(back.fallQuestion?.answer, .airChanged)
    }

    func testAnOlderFileStillReads() throws {
        let json = """
        {"peopleChanges":[{"at":"2027-01-15T08:00:00Z","people":3}],"airChangedAt":[],"airCleanerRunning":false}
        """
        let air = try JSONCoding.decoder().decode(CO2SessionAir.self, from: Data(json.utf8))
        XCTAssertNil(air.fallQuestion)
        XCTAssertEqual(air.peopleChanges.first?.people, 3)
        XCTAssertFalse(CO2AirForm.needsPrefill(saved: air))
    }

    func testTheFileSaysWhatWasSuggestedAndAnswered() throws {
        let fall = try aFall()
        var form = CO2AirForm()
        form.answer(.neither, about: fall, at: at(100))
        let air = CO2SessionAir.answered(form.fallQuestion, to: nil)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(air)) as? [String: Any])
        let question = try XCTUnwrap(saved["fallQuestion"] as? [String: Any])
        XCTAssertEqual(question["answer"] as? String, "neither")
        XCTAssertNotNil(question["suggestedAt"])
        XCTAssertNotNil(question["answeredAt"])
        XCTAssertNotNil(question["fromPPM"])
        XCTAssertNotNil(question["toPPM"])
        XCTAssertNil(question["rowAt"])
        XCTAssertEqual(try JSONCoding.decoder().decode(CO2SessionAir.self, from: JSONCoding.encoder().encode(air)), air)
    }

    // MARK: The words

    func testTheQuestionSaysTheClockAndNoAnswer() throws {
        let line = CO2SessionText.fallQuestion(at: at(130), readingFrom: start, to: at(180), timeZone: utc)
        XCTAssertEqual(line, "CO2 started falling around 10:10. What happened?")
    }

    func testTheQuestionSaysMorningOrAfternoonWhenTheReadingRunsThroughBoth() {
        XCTAssertEqual(CO2SessionText.fallQuestion(at: at(300), readingFrom: start, to: at(500), timeZone: utc),
                       "CO2 started falling around 1:00 PM. What happened?")
    }

    func testTheQuestionSaysTheDayOfAReadingOverSeveralDays() {
        XCTAssertEqual(CO2SessionText.fallQuestion(at: at(24 * 60 + 130), readingFrom: start, to: at(3 * 24 * 60), timeZone: utc),
                       "CO2 started falling around Sat 10:10 AM. What happened?")
    }

    func testTheWordsNeverSayTheRoomEmptied() {
        let question = CO2SessionText.fallQuestion(at: at(130), readingFrom: start, to: at(180), timeZone: utc).lowercased()
        for word in ["empt", "left", "window", "open"] {
            XCTAssertFalse(question.contains(word), "the question can't lean on an answer: \(word)")
        }
        XCTAssertEqual(CO2SessionText.fallEveryoneLeft, "Everyone left")
        XCTAssertEqual(CO2SessionText.fallAirChanged, "A window, door, or fan changed")
        XCTAssertEqual(CO2SessionText.fallNeither, "Neither")
    }

    func testTheWordsPassTheAppsChecks() {
        let texts = CO2SessionText.allTexts
        XCTAssertTrue(texts.contains(CO2SessionText.fallEveryoneLeft))
        XCTAssertTrue(texts.contains(CO2SessionText.fallAirChanged))
        XCTAssertTrue(texts.contains(CO2SessionText.fallNeither))
        XCTAssertTrue(texts.contains { $0.hasPrefix("CO2 started falling around") })
    }

    // MARK: The 3-day reminder's permission

    func testStartingAReadingNeverAsksAndSchedulesOnlyWithPermission() {
        XCTAssertTrue(CO2ReminderPermission.schedulesAtStart(.given))
        XCTAssertFalse(CO2ReminderPermission.schedulesAtStart(.notAsked))
        XCTAssertFalse(CO2ReminderPermission.schedulesAtStart(.refused))
    }

    func testOnlyAStopWithTheQuestionNotYetAskedAsks() {
        XCTAssertTrue(CO2ReminderPermission.asksAfterStop(.notAsked, aReadingIsRunning: false))
        XCTAssertFalse(CO2ReminderPermission.asksAfterStop(.given, aReadingIsRunning: false))
        XCTAssertFalse(CO2ReminderPermission.asksAfterStop(.refused, aReadingIsRunning: false))
        XCTAssertFalse(CO2ReminderPermission.asksAfterStop(.notAsked, aReadingIsRunning: true), "a new reading has begun: starting never asks")
    }

    func testTheQuestionWaitsForTheFinishedReadingToOpen() {
        XCTAssertGreaterThanOrEqual(CO2ReminderPermission.secondsAfterStop, 1, "a push takes about a third of a second")
    }

    // MARK: The minutes left out

    func testAMissingMinutesReasonReadsNaturallyWithOthers() {
        XCTAssertEqual(CO2SessionText.leftOutLine(CO2SessionQuality(minutesRun: 400, settling: 5, kept: 91, flagged: 304, stuck: 0, moved: 0, breath: 4, gap: 300)),
                       "304 minutes left out: someone breathed on the sensor, and some have no reading.")
        XCTAssertEqual(CO2SessionText.leftOutLine(CO2SessionQuality(minutesRun: 60, settling: 5, kept: 40, flagged: 15, stuck: 5, moved: 0, breath: 6, gap: 4)),
                       "15 minutes left out: the sensor kept repeating one reading, someone breathed on the sensor, and some have no reading.")
    }

    func testAMissingMinutesReasonAloneAndOtherPairsStayAsTheyWere() {
        XCTAssertEqual(CO2SessionText.leftOutLine(CO2SessionQuality(minutesRun: 60, settling: 5, kept: 45, flagged: 10, stuck: 0, moved: 0, breath: 0, gap: 10)),
                       "10 minutes left out: the sensor has no reading for them.")
        XCTAssertEqual(CO2SessionText.leftOutLine(CO2SessionQuality(minutesRun: 60, settling: 5, kept: 45, flagged: 10, stuck: 0, moved: 5, breath: 5, gap: 0)),
                       "10 minutes left out: the sensor was moved and someone breathed on the sensor.")
    }
}
