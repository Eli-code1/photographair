import XCTest
@testable import IndoorAirMapperCore

/// Build 78's design review: what the fresh air screens can say, by the fit's own rules.
final class CO2AirDesignTests: XCTestCase {
    static let door = UUID()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15 08:00 UTC, a Friday
    private let utc = TimeZone(identifier: "UTC")!
    private let sensor = "Aranet4 12345"

    private func session() -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "", sensorIntervalSeconds: 60)
    }

    private func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }

    private func minutes(run: Int, secondInMinute: (Int) -> Double = { _ in 0 }, ppm: (Int) -> Int) -> [CO2SessionMinute] {
        let readings = (0..<run).map { minute in
            CO2Reading(time: at(Double(minute)).addingTimeInterval(secondInMinute(minute)), co2PPM: ppm(minute), temperatureCelsius: 21 + Double(minute % 2) * 0.1,
                       humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .history)
        }
        return CO2SessionRules.minutes(start: start, stop: at(Double(run)), sensorID: sensor, readings: readings)
    }

    private func moving(_ minute: Int) -> Int { 600 + minute * 10 }
    private func steady(_ minute: Int) -> Int { 600 + (minute % 4) * 3 }

    // MARK: Why the fresh air can't be worked out

    func testWhyNotGivesTheRefusalsOfTheFitInItsOrder() {
        XCTAssertEqual(CO2AirRules.whyNot(minutes: minutes(run: 18, ppm: moving), volumeCubicMeters: nil), .noRoomSize)
        XCTAssertEqual(CO2AirRules.whyNot(minutes: minutes(run: 18, ppm: moving), volumeCubicMeters: 0), .noRoomSize)
        XCTAssertEqual(CO2AirRules.whyNot(minutes: [], volumeCubicMeters: 75), .tooFewReadings)
        XCTAssertEqual(CO2AirRules.whyNot(minutes: minutes(run: 18, ppm: moving), volumeCubicMeters: 75), .tooFewReadings)
        XCTAssertEqual(CO2AirRules.whyNot(minutes: minutes(run: 90, ppm: steady), volumeCubicMeters: 75), .tooLittleChange)
        XCTAssertNil(CO2AirRules.whyNot(minutes: minutes(run: 90, ppm: moving), volumeCubicMeters: 75))
    }

    /// The form's guards and the fit's can't drift: on every length and curve, what whyNot refuses
    /// the fit refuses with the same reason.
    func testWhyNotAgreesWithTheFitOnEveryLengthAndCurve() {
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)])
        for run in [0, 5, 6, 20, 35, 36, 37, 40] {
            for curve in [moving, steady] {
                let built = minutes(run: run, ppm: curve)
                guard let reason = CO2AirRules.whyNot(minutes: built, volumeCubicMeters: 75) else { continue }
                XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: built, air: air, volumeCubicMeters: 75)) { error in
                    XCTAssertEqual(error as? CO2AirRules.Refusal, reason, "run \(run)")
                }
            }
        }
    }

    func testTheCoachAndWhyNotReadTheSameEdge() {
        for run in [10, 35, 36, 90] {
            let built = minutes(run: run, ppm: steady)
            let coach = CO2ReadingCoach.look(minutes: built, volumeCubicMeters: 75)
            switch CO2AirRules.whyNot(minutes: built, volumeCubicMeters: 75) {
            case .tooFewReadings: XCTAssertEqual(coach, .tooSoon)
            // Build 84: past the length, the free-background method decides; a flat line never fell in an empty room.
            case .tooLittleChange: XCTAssertEqual(coach, .needsEmptyRoom)
            case nil: XCTAssertNotEqual(coach, .tooSoon)
            default: XCTFail("run \(run)")
            }
        }
    }

    // MARK: The promised length

    /// Someone who stops at the promised time isn't turned away for being too short, wherever in its
    /// minute each reading landed.
    func testAReadingOfThePromisedLengthIsNotTooShort() {
        let run = CO2AirRules.promisedMinutes
        XCTAssertEqual(run, 40)
        let late = minutes(run: run, secondInMinute: { $0 <= CO2SessionRules.settleMinutes ? 59 : 0 }, ppm: moving)
        XCTAssertNil(CO2AirRules.whyNot(minutes: late, volumeCubicMeters: 75))
        // Three minutes can go missing at the far end as well.
        let shorter = minutes(run: run - 3, secondInMinute: { $0 <= CO2SessionRules.settleMinutes ? 59 : 0 }, ppm: moving)
        XCTAssertNil(CO2AirRules.whyNot(minutes: shorter, volumeCubicMeters: 75))
    }

    func testEveryPromiseSaysTheSameLength() {
        XCTAssertEqual(CO2SessionText.airNeedsReadings, "This reading is too short: read for at least 40 minutes, then try again.")
    }

    // MARK: The plain line in place of the form

    func testTheLinesInPlaceOfTheForm() {
        XCTAssertEqual(CO2SessionText.whyNotLine(.tooFewReadings, minutes: minutes(run: 18, ppm: moving)), "Read for at least 40 minutes to get the air exchange: this one ran 18.")
        // Task b85: the owner read the old line ("Read again while people come in or leave: CO2 barely moved in
        // this one") and still didn't know there was no fresh air, or why. It says that first now, then why with
        // the reading's own swing and the swing the fit needs, then what to do next time.
        XCTAssertEqual(CO2SessionText.whyNotLine(.tooLittleChange, minutes: minutes(run: 90, ppm: { $0 < 45 ? 870 : 900 })),
                       "The app couldn't work out the air exchange: CO2 changed by only 30 ppm, and it needs to rise or fall by at least 100 ppm to show how fast the air changes. Next time, close the door and leave the room for about 2 hours with the sensor running, and mark when you left.")
        // Refused by Work out with the people entered: the readings fit too many answers.
        XCTAssertEqual(CO2SessionText.refusalLine(.tooLittleChange),
                       "The app couldn't work out the air exchange: these readings fit too wide a range to give one number. Next time, close the door and leave the room for about 2 hours with the sensor running, and mark when you left.")
        XCTAssertEqual(CO2SessionText.whyNotLine(.noRoomSize, minutes: []), "Scan the room first: the air exchange depends on its size.")
    }

    /// A long reading with few usable minutes: "this one ran 90" would read as a mistake.
    func testALongReadingWithTooFewUsableMinutesSaysThat() {
        var built = minutes(run: 90, ppm: moving)
        for index in built.indices where index >= 25 { built[index].reading = nil; built[index].flags.insert(.gap) }
        XCTAssertEqual(CO2AirRules.whyNot(minutes: built, volumeCubicMeters: 75), .tooFewReadings)
        XCTAssertEqual(CO2SessionText.whyNotLine(.tooFewReadings, minutes: built), "Read for at least 40 minutes to get the air exchange: only 20 of this one's minutes could be used.")
    }

    // MARK: The past row

    private func finished(minutes run: Int) -> CO2Session {
        var result = session()
        result.stoppedAt = at(Double(run))
        result.logReadAt = result.stoppedAt
        result.quality = CO2SessionQuality(minutes(run: run, ppm: moving))
        return result
    }

    private func estimate(_ airChanges: [Double], _ litersPerSecond: [Double], fits: Bool = true) -> CO2SessionAir.Estimate {
        CO2SessionAir.Estimate(volumeCubicMeters: 75, airChangesPerHour: airChanges, litersPerSecond: litersPerSecond, exhalationRate: 0.5, rootMeanSquarePPM: 10, readingsUsed: 100, fitsTheReadings: fits, infectionRiskPercent: nil, exposedPeople: 1, modelVersion: "test")
    }

    /// Task b85j, fix round 2: a reading worked out by CAiMIRA before the new method shows no CAiMIRA number on the
    /// row, one stretch or several: it asks to be worked out again (the owner's decision A).
    func testThePastRowSaysTheNumberOnEveryStretch() {
        var answered = finished(minutes: 90)
        answered.air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)], estimate: estimate([1.1], [50]))
        XCTAssertEqual(CO2SessionText.pastRowAirLine(answered, whyNot: nil), AirExchangeText.legacyRowLine)
        answered.air?.estimate = estimate([1.1, 3], [50, 96])
        XCTAssertEqual(CO2SessionText.pastRowAirLine(answered, whyNot: nil), AirExchangeText.legacyRowLine)
    }

    /// Task b85: the owner's reading on build 81 stayed on the list with no fresh air line and no reason. A
    /// finished reading with its log in and no number always says why, in the page's own words.
    func testThePastRowSaysWhyWhenItCannotWork() {
        let flat = minutes(run: 90, ppm: { $0 < 45 ? 870 : 900 })
        XCTAssertEqual(CO2SessionText.pastRowAirLine(finished(minutes: 90), whyNot: nil, minutes: flat), CO2SessionText.freshAirTapToWorkOut)
        XCTAssertEqual(CO2SessionText.pastRowAirLine(finished(minutes: 90), whyNot: .noRoomSize, minutes: flat), CO2SessionText.whyNotScan)
        // The row and the page say the same.
        for (why, built) in [(CO2AirRules.Refusal.tooLittleChange, flat), (.tooFewReadings, minutes(run: 18, ppm: moving)), (.tooFewReadings, minutes(run: 90, ppm: moving))] {
            XCTAssertEqual(CO2SessionText.pastRowAirLine(finished(minutes: built.count), whyNot: why, minutes: built), CO2SessionText.whyNotLine(why, minutes: built))
        }
        XCTAssertEqual(CO2SessionText.pastRowAirLine(finished(minutes: 18), whyNot: .tooFewReadings, minutes: minutes(run: 18, ppm: moving)),
                       "Read for at least 40 minutes to get the air exchange: this one ran 18.")
    }

    /// Task b85: the owner's 3:47 PM reading (CO2 rose from about 880 to 1,100 ppm, then fell and levelled off
    /// above 900) was answered "Everyone Left" while the owner stayed, and the screen said only "someone may still
    /// have been there". A synthetic copy of that shape: 2 people for 25 minutes, then 1 for 40, 3 air changes an
    /// hour in 40 m3, so the room levels off at about 870 ppm with one person in it.
    private func twoThenOne(_ minute: Int) -> Int {
        let outdoor = Caimira.CO2DataModel.atmosphereConcentration
        let perPerson = 430.0
        let rate = 3.0
        let start = 876.0
        let twoLevel = outdoor + 2 * perPerson
        let top = twoLevel - (twoLevel - start) * exp(-rate * 25 / 60)
        let curve = minute < 25 ? twoLevel - (twoLevel - start) * exp(-rate * Double(minute) / 60)
            : outdoor + perPerson + (top - outdoor - perPerson) * exp(-rate * Double(minute - 25) / 60)
        // A wobble of a few ppm, as a real sensor has: five equal readings in a row are flagged as stuck.
        return Int(curve.rounded()) + [0, 3, -2][minute % 3]
    }

    func testSomeoneWhoStayedIsToldWhatToChange() throws {
        let built = minutes(run: 65, ppm: twoThenOne)
        XCTAssertNil(CO2AirRules.whyNot(minutes: built, volumeCubicMeters: 40))
        let fall = try XCTUnwrap(CO2FallFinder.firstFall(minutes: built))

        // Everyone Left, with the owner still there: the fall levels off well above outdoor air.
        var left = CO2AirForm()
        left.answer(.everyoneLeft, about: fall, at: at(70))
        let doubted = try CO2AirRules.estimate(session: session(), minutes: built, air: left.air(startedAt: start), volumeCubicMeters: 40)
        XCTAssertFalse(doubted.fitsTheReadings)
        let level = try XCTUnwrap(doubted.levelsOffAtPPM)
        XCTAssertEqual(level, 870, accuracy: 30)
        var reading = finished(minutes: 65)
        reading.air = left.air(startedAt: start)
        reading.air?.estimate = doubted
        let rounded = Int((level / 10).rounded()) * 10
        let line = "CO2 leveled off around \(rounded) ppm, well above outdoor air (about 440), so someone was likely still in the room. If someone stayed, set the people row where CO2 started falling to how many stayed (not 0), then tap Work Out the Air Exchange."
        // Task b85j, fix round 2: the doubt stays in the CAiMIRA fit's own words, and no screen shows it now.
        XCTAssertEqual(CO2SessionText.pastRowAirLine(reading, whyNot: nil), AirExchangeText.legacyRowLine)
        XCTAssertEqual(CO2SessionText.doubtLine(doubted), line)
    }

    /// What the line asks for: 2 people at the start, and the fall's row stepped up from 0 to 1. The doubt about the
    /// level goes, and whatever the fit says next is its own words. Whether a number comes is the pinned-down rule's
    /// (docs/CAIMIRA.md, unchanged here): on this noise-free curve it refused every fall length tried, 20 to 90
    /// minutes, which the task b85 report raises for the controller. The outcomes are printed for the report.
    func testTheFormsPathForSomeoneWhoStayed() throws {
        var outcomes: [String] = []
        for fallMinutes in [20, 40, 60, 90] {
            let built = minutes(run: 25 + fallMinutes, ppm: twoThenOne)
            let fall = try XCTUnwrap(CO2FallFinder.firstFall(minutes: built))
            var stayed = CO2AirForm()
            stayed.answer(.everyoneLeft, about: fall, at: at(200))
            stayed.peopleAtStart = 2
            let index = try XCTUnwrap(stayed.peopleRows.firstIndex { $0.people == 0 })
            stayed.peopleRows[index].people = 1
            do {
                let estimate = try CO2AirRules.estimate(session: session(), minutes: built, air: stayed.air(startedAt: start), volumeCubicMeters: 40)
                XCTAssertNil(estimate.levelsOffAtPPM, "\(fallMinutes)")
                outcomes.append("fall \(fallMinutes) min: ach=\(estimate.airChangesPerHour) fits=\(estimate.fitsTheReadings)")
            } catch let refusal as CO2AirRules.Refusal {
                outcomes.append("fall \(fallMinutes) min: refused \(refusal)")
                // Not the level any more, and a refusal the screen has words for.
                XCTAssertEqual(refusal, .tooLittleChange, "\(fallMinutes)")
                XCTAssertEqual(CO2SessionText.refusalLine(refusal), CO2SessionText.airNeedsChange)
            }
        }
        print("B85 someone stayed: " + outcomes.joined(separator: "; "))
    }

    /// Work out was tapped and refused: the row says the saved reason, not "tap to work it out" again.
    func testThePastRowSaysTheSavedRefusal() {
        var refused = finished(minutes: 90)
        refused.air = CO2SessionAir(peopleChanges: [.init(at: start, people: 1)], refusal: CO2AirRules.Refusal.tooLittleChange.rawValue)
        XCTAssertEqual(CO2SessionText.pastRowAirLine(refused, whyNot: nil), CO2SessionText.airNeedsChange)
        refused.air?.refusal = CO2AirRules.notWorkedOut
        XCTAssertEqual(CO2SessionText.pastRowAirLine(refused, whyNot: nil), CO2SessionText.airNotWorkedOut)
        // Asked for a scan, and the room has a size now (no reason from `whyNot`): it can be worked out again.
        refused.air?.refusal = CO2AirRules.Refusal.noRoomSize.rawValue
        XCTAssertEqual(CO2SessionText.pastRowAirLine(refused, whyNot: nil), CO2SessionText.freshAirTapToWorkOut)
        // Only a question answered, nothing worked out: still the offer.
        refused.air = CO2SessionAir.answered(nil, to: nil)
        XCTAssertEqual(CO2SessionText.pastRowAirLine(refused, whyNot: nil), CO2SessionText.freshAirTapToWorkOut)
    }

    /// A reading still waiting for its log, or still running, has its own line on the row.
    func testThePastRowLeavesTheWaitToItsOwnLine() {
        var waiting = finished(minutes: 90)
        waiting.logReadAt = nil
        XCTAssertNil(CO2SessionText.pastRowAirLine(waiting, whyNot: .tooFewReadings, minutes: []))
    }

    // MARK: Labeled stretches

    func testTheStretchesAreTheFitsStretches() throws {
        let built = minutes(run: 60, ppm: moving)
        // Before the first kept reading, after the last, and twice the same: the fit drops them.
        let times = [at(1), at(30), at(30), at(200)]
        let stretches = CO2AirRules.stretches(minutes: built, airChangedAt: times)
        XCTAssertEqual(stretches.count, 2)
        XCTAssertEqual(stretches[0].start, at(5))
        XCTAssertEqual(stretches[0].end, at(30))
        XCTAssertEqual(stretches[1].start, at(30))
        XCTAssertEqual(stretches[1].end, at(59))
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2), .init(at: at(30), people: 0)], airChangedAt: times)
        // Audit TEST-10: this used to check the fit only when it gave a number, and on this made-up line it never did
        // (the air changes can't be told apart), so the claim went unchecked. It's refused, said so here...
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: built, air: air, volumeCubicMeters: 75))
        // ...and checked on a room the fit can read (75 m3, 3 people for 90 minutes, 1.5 air changes an hour, the room
        // of CO2AirRulesTests), with marks before the first kept reading and after the last, which both drop.
        let run = 180
        let hours = (0..<run).map { Double($0) / 60 }
        let model = try Caimira.CO2DataModel(volume: 75, occupancy: Caimira.IntPiecewiseConstant(transitionTimes: [0, 1.5, hours[run - 1]], values: [3, 0]),
                                             ventilationTransitionTimes: [0, hours[run - 1]], times: hours,
                                             concentrations: hours.map { _ in 0 }, startConcentration: 900)
        let curve = model.predicted(exhalationRate: 0.6, airChanges: [1.5])
        let room = minutes(run: run) { Int(curve[$0].rounded()) }
        let marks = [at(1), at(400)]
        let roomStretches = CO2AirRules.stretches(minutes: room, airChangedAt: marks)
        XCTAssertEqual(roomStretches.count, 1)
        let roomAir = CO2SessionAir(peopleChanges: [.init(at: start, people: 3), .init(at: at(90), people: 0)], airChangedAt: marks)
        let fit = try CO2AirRules.estimate(session: session(), minutes: room, air: roomAir, volumeCubicMeters: 75)
        XCTAssertEqual(fit.airChangesPerHour.count, roomStretches.count)
    }

    func testAnAnswerLineOfOneStretchHasNoTimes() {
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 20)], estimate: estimate([2.7], [113.4]))
        let lines = CO2SessionText.airAnswerLines(air: air, minutes: minutes(run: 60, ppm: moving), timeZone: utc)
        XCTAssertEqual(lines, [CO2AirAnswerLine(headline: "About 2.7 air changes an hour",
                                                detail: "At this rate, CO2 above background would halve in about 15 minutes.")])
    }

    func testEachStretchIsLabeledWithItsTimes() {
        let change = at(29)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2), .init(at: at(10), people: 0)], airChangedAt: [change], estimate: estimate([1.1, 3], [50, 96]))
        let lines = CO2SessionText.airAnswerLines(air: air, minutes: minutes(run: 60, ppm: moving), timeZone: utc)
        XCTAssertEqual(lines.map(\.headline), ["8:05 to 8:29 AM: about 1.1 air changes an hour", "8:29 to 8:59 AM: about 3.0 air changes an hour"])
        XCTAssertEqual(lines[0].detail, "At this rate, CO2 above background would halve in about 38 minutes.")
        XCTAssertEqual(lines[1].detail, "At this rate, CO2 above background would halve in about 14 minutes.")
    }

    func testTheArithmeticOfTheDetailAtItsEdges() {
        // The owner (build 79): the liters a second aren't relevant on a screen; they stay in the file.
        XCTAssertEqual(CO2SessionText.airDetail(airChangesPerHour: 0.2), "At this rate, CO2 above background would halve in about 208 minutes.")
        XCTAssertEqual(CO2SessionText.airDetail(airChangesPerHour: 60), "At this rate, CO2 above background would halve in about a minute.")
        XCTAssertEqual(CO2SessionText.airDetail(airChangesPerHour: 2.7), "At this rate, CO2 above background would halve in about 15 minutes.")
        // No fresh air: the headline alone.
        XCTAssertNil(CO2SessionText.airDetail(airChangesPerHour: 0))
    }

    func testTimesAcrossNoonAndAcrossMidnight() {
        let noon = Date(timeIntervalSince1970: 1_800_000_000 + 3.5 * 3600)  // 11:30 AM
        XCTAssertEqual(CO2SessionText.clockRange(from: noon, to: noon.addingTimeInterval(3600), timeZone: utc), "11:30 AM to 12:30 PM")
        let late = Date(timeIntervalSince1970: 1_800_000_000 + 15.5 * 3600)  // 11:30 PM, Friday
        XCTAssertEqual(CO2SessionText.clockRange(from: late, to: late.addingTimeInterval(3600), timeZone: utc), "Fri 11:30 PM to Sat 12:30 AM")
    }

    func testMostPeopleInAStretch() {
        let changes: [CO2SessionAir.PeopleChange] = [.init(at: start, people: 2), .init(at: at(10), people: 20), .init(at: at(30), people: 0)]
        XCTAssertEqual(CO2AirRules.mostPeople(in: DateInterval(start: at(5), end: at(29)), changes: changes), 20)
        XCTAssertEqual(CO2AirRules.mostPeople(in: DateInterval(start: at(31), end: at(59)), changes: changes), 0)
        XCTAssertEqual(CO2AirRules.mostPeople(in: DateInterval(start: at(1), end: at(9)), changes: changes), 2)
    }

    // MARK: A new row's time

    func testANewRowDefaultsToWhenCO2MovedMost() throws {
        // Flat, then a jump at minute 30, flat again.
        let built = minutes(run: 60) { $0 < 30 ? 600 + ($0 % 4) * 3 : 900 + ($0 % 4) * 3 }
        let time = try XCTUnwrap(CO2AirRules.defaultChangeTime(minutes: built))
        XCTAssertEqual(time.timeIntervalSince(at(30)), 0, accuracy: 3 * 60)
    }

    func testANewRowDefaultsToTheMiddleWhenCO2BarelyMoved() throws {
        let time = try XCTUnwrap(CO2AirRules.defaultChangeTime(minutes: minutes(run: 65, ppm: steady)))
        XCTAssertEqual(time.timeIntervalSince(at(35)), 0, accuracy: 60)
    }

    /// The bug: a row left at the stop time was silently unused.
    func testTheDefaultAlwaysFallsInsideWhatTheFitUses() throws {
        for curve in [moving, steady, { (minute: Int) in 1200 - minute * 10 }] {
            let built = minutes(run: 60, ppm: curve)
            let kept = CO2AirRules.keptReadings(built)
            let time = try XCTUnwrap(CO2AirRules.defaultChangeTime(minutes: built))
            XCTAssertGreaterThan(time, try XCTUnwrap(kept.first?.time))
            XCTAssertLessThan(time, try XCTUnwrap(kept.last?.time))
        }
    }

    func testASecondRowDoesNotLandOnTheFirst() throws {
        let built = minutes(run: 60) { $0 < 30 ? 600 + ($0 % 4) * 3 : 900 + ($0 % 4) * 3 }
        let first = try XCTUnwrap(CO2AirRules.defaultChangeTime(minutes: built))
        let second = try XCTUnwrap(CO2AirRules.defaultChangeTime(minutes: built, avoiding: [first]))
        XCTAssertGreaterThan(abs(second.timeIntervalSince(first)), 5 * 60)
    }

    /// The jump across a stretch with no readings is only time passing.
    func testAJumpAcrossAGapIsNotCO2Moving() throws {
        var built = minutes(run: 120) { $0 < 60 ? 600 + $0 * 2 : 1200 + ($0 - 60) * 3 }
        for index in 55..<65 { built[index].reading = nil; built[index].flags = [.gap] }
        let time = try XCTUnwrap(CO2AirRules.defaultChangeTime(minutes: built))
        XCTAssertGreaterThan(abs(time.timeIntervalSince(at(65))), 2 * 60)
    }

    func testANewRowWithNoKeptMinutesIsInTheMiddleOfTheReading() throws {
        let empty = CO2SessionRules.minutes(start: start, stop: at(20), sensorID: sensor, readings: [])
        XCTAssertEqual(CO2AirRules.defaultChangeTime(minutes: empty), at(10))
        XCTAssertNil(CO2AirRules.defaultChangeTime(minutes: []))
    }

    // MARK: Prefilled changes

    private func change(_ minute: Double, target: OpeningLogTarget = .surface(CO2AirDesignTests.door), from old: String? = "closed", to new: String = "open", source: OpeningChangeSource = .user) -> OpeningStateLogEntry {
        .change(target: target, targetName: "All windows", surfaceKind: nil, from: old, to: new, occurredAt: at(minute), recordedAt: at(minute), source: source)
    }

    private func log(_ entries: [OpeningStateLogEntry]) -> OpeningStateLog {
        OpeningStateLog(roomID: UUID(), entries: entries)
    }

    func testChangesInsideTheReadingArePrefilled() {
        let result = CO2AirPrefill.airChanges(log: log([change(-10, from: "open", to: "closed"), change(20), change(70, from: "open", to: "closed")]), start: start, stop: at(60))
        XCTAssertEqual(result, [at(20)])
    }

    func testOnlyThePersonsChangesCount() {
        XCTAssertEqual(CO2AirPrefill.airChanges(log: log([change(20, source: .scan)]), start: start, stop: at(60)), [])
    }

    func testChangesWithinSixMinutesAreOne() {
        let door = OpeningLogTarget.surface(UUID())
        let result = CO2AirPrefill.airChanges(log: log([change(20), change(26, target: door), change(33, target: .surface(UUID()), from: "open", to: "closed")]), start: start, stop: at(60))
        XCTAssertEqual(result, [at(20), at(33)])
    }

    /// Saying what a door is for the first time isn't a change of the air.
    func testARecordOfTheStateIsNotAChange() {
        let result = CO2AirPrefill.airChanges(log: log([change(10, from: nil), change(20, from: "unknown"), change(30, from: "closed", to: "unknown")]), start: start, stop: at(60))
        XCTAssertEqual(result, [])
    }

    func testACorrectedChangeTakesItsCorrectedValue() throws {
        let wrong = change(20)
        let correction = try OpeningStateLogEntry.correction(of: wrong, to: "closed", recordedAt: at(21), note: nil)
        XCTAssertEqual(CO2AirPrefill.airChanges(log: log([wrong, correction]), start: start, stop: at(60)), [])
    }

    /// A change near an end leaves too few minutes on one side for its own number. Filled in by itself it
    /// could turn a reading that works into a refusal, or a number from three readings, so it isn't
    /// prefilled. The person can still add it by hand, and then the words say the way out.
    func testAPrefilledChangeThatCutsAStretchTooShort() {
        let built = minutes(run: 60) { 600 + min($0, 45) * 10 }
        let logged = CO2AirPrefill.airChanges(log: log([change(8), change(30, from: "open", to: "closed"), change(57)]), start: start, stop: at(60))
        XCTAssertEqual(logged, [at(8), at(30), at(57)])
        let fitting = CO2AirPrefill.leavingEnoughBeside(logged, minutes: built)
        XCTAssertEqual(fitting, [at(30)])
        XCTAssertFalse(CO2AirRules.hasShortStretch(minutes: built, airChangedAt: fitting))
        XCTAssertTrue(CO2AirRules.hasShortStretch(minutes: built, airChangedAt: [at(8)]))
        XCTAssertEqual(CO2AirPrefill.leavingEnoughBeside([at(8)], minutes: []), [], "no readings, nothing worth marking")
        XCTAssertEqual(CO2SessionText.refusalLine(.airChangesTooClose), "A window, door, or fan change leaves too few minutes on one side: remove it, or read longer.")
        XCTAssertEqual(CO2SessionText.refusalLine(.tooLittleChange), CO2SessionText.airNeedsChange)
        XCTAssertEqual(CO2SessionText.refusalLine(.noRoomSize), CO2SessionText.airNeedsScan)
        XCTAssertEqual(CO2SessionText.refusalLine(.noPeople), CO2SessionText.airNeedsPeople)
        XCTAssertEqual(CO2SessionText.refusalLine(.tooFewReadings), CO2SessionText.airNeedsReadings)
    }

    /// Each change kept leaves the fit enough readings for all its numbers, so the prefill alone never
    /// makes a reading that passes `whyNot` too short.
    func testThePrefillNeverMakesAWorkableReadingTooShort() {
        let built = minutes(run: 40, ppm: moving)
        XCTAssertNil(CO2AirRules.whyNot(minutes: built, volumeCubicMeters: 75))
        let kept = CO2AirPrefill.leavingEnoughBeside(stride(from: 1.0, to: 40, by: 2).map(at), minutes: built)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)], airChangedAt: kept)
        XCTAssertFalse(kept.isEmpty)
        XCTAssertFalse(CO2AirRules.hasShortStretch(minutes: built, airChangedAt: kept))
        do {
            _ = try CO2AirRules.estimate(session: session(), minutes: built, air: air, volumeCubicMeters: 75)
        } catch {
            XCTAssertNotEqual(error as? CO2AirRules.Refusal, .tooFewReadings)
        }
    }

    // MARK: The form against what was worked out

    func testAFormFromASavedAnswerIsNotChanged() {
        let saved = CO2SessionAir(peopleChanges: [.init(at: start, people: 20), .init(at: at(30), people: 0)], airChangedAt: [at(40)], airCleanerRunning: nil, estimate: estimate([1], [10]))
        let form = CO2AirForm(saved: saved, prefilledAirChanges: [at(10)])
        XCTAssertEqual(form.peopleAtStart, 20)
        XCTAssertEqual(form.peopleRows.map(\.people), [0])
        XCTAssertEqual(form.airRows.map(\.at), [at(40)], "a saved answer wins over the log")
        XCTAssertFalse(form.differs(from: saved, startedAt: start))
    }

    func testAChangedFormDiffers() {
        let saved = CO2SessionAir(peopleChanges: [.init(at: start, people: 20)], estimate: estimate([1], [10]))
        var form = CO2AirForm(saved: saved, prefilledAirChanges: [])
        form.peopleAtStart = 21
        XCTAssertTrue(form.differs(from: saved, startedAt: start))
        form.peopleAtStart = 20
        form.airCleanerRunning = true
        XCTAssertTrue(form.differs(from: saved, startedAt: start))
        form.airCleanerRunning = false
        form.airRows.append(.init(at: at(30)))
        XCTAssertTrue(form.differs(from: saved, startedAt: start))
        form.airRows.removeAll()
        form.peopleRows.append(.init(at: at(30), people: 0))
        XCTAssertTrue(form.differs(from: saved, startedAt: start))
    }

    func testOrderOfTheRowsDoesNotMakeAFormDiffer() {
        let saved = CO2SessionAir(peopleChanges: [.init(at: start, people: 2), .init(at: at(10), people: 3), .init(at: at(20), people: 4)])
        var form = CO2AirForm(saved: saved, prefilledAirChanges: [])
        form.peopleRows.reverse()
        XCTAssertFalse(form.differs(from: saved, startedAt: start))
    }

    func testANewFormIsPrefilledAndHasNothingToDifferFrom() {
        let form = CO2AirForm(saved: nil, prefilledAirChanges: [at(10)])
        XCTAssertEqual(form.peopleAtStart, 1, "people at the start isn't prefilled")
        XCTAssertEqual(form.airRows.map(\.at), [at(10)])
        XCTAssertFalse(form.differs(from: nil, startedAt: start))
        let air = form.air(startedAt: start)
        XCTAssertEqual(air.peopleChanges, [.init(at: start, people: 1)])
        XCTAssertEqual(air.airChangedAt, [at(10)])
    }

    // MARK: The minutes left out

    func testOnlySomethingRealLeftOutIsSaid() {
        XCTAssertNil(CO2SessionText.leftOutLine(CO2SessionQuality(minutesRun: 18, settling: 5, kept: 13, flagged: 0, stuck: 0, moved: 0, breath: 0, gap: 0)))
        XCTAssertEqual(CO2SessionText.leftOutLine(CO2SessionQuality(minutesRun: 18, settling: 5, kept: 9, flagged: 4, stuck: 0, moved: 0, breath: 4, gap: 0)), "4 minutes left out: someone breathed on the sensor.")
        XCTAssertEqual(CO2SessionText.leftOutLine(CO2SessionQuality(minutesRun: 18, settling: 5, kept: 12, flagged: 1, stuck: 0, moved: 1, breath: 0, gap: 0)), "1 minute left out: the sensor was moved.")
        XCTAssertEqual(CO2SessionText.leftOutLine(CO2SessionQuality(minutesRun: 60, settling: 5, kept: 40, flagged: 15, stuck: 5, moved: 0, breath: 6, gap: 4)), "15 minutes left out: the sensor kept repeating one reading, someone breathed on the sensor, and some have no reading.")
    }

    func testNoScreenTextSpeaksOfSettling() {
        for text in CO2SessionText.allTexts {
            XCTAssertFalse(text.lowercased().contains("settl"), text)
        }
    }

    func testTheCurrentLineUnderTheValue() {
        XCTAssertEqual(CO2SensorText.currentLine(ageSeconds: 5, sensorID: sensor), "Aranet4 12345, just now")
        XCTAssertEqual(CO2SensorText.currentLine(ageSeconds: 130, sensorID: sensor), "Aranet4 12345, 2 min ago")
        XCTAssertEqual(CO2SensorText.currentLine(ageSeconds: nil, sensorID: sensor), "Aranet4 12345, not seen yet")
    }

    // MARK: Reading a waiting log

    func testTheOldestFinishedReadingOnThatSensorWaitsForItsLog() {
        var read = session()
        read.stoppedAt = at(10)
        read.logReadAt = at(11)
        var waiting = session()
        waiting.stoppedAt = at(20)
        var other = session()
        other.sensorID = "Aranet4 2A7F1"
        other.stoppedAt = at(30)
        let running = session()
        let sessions = [read, waiting, other, running]
        XCTAssertEqual(CO2CatchUp.waitingForLog(sessions, sensorID: sensor)?.id, waiting.id)
        XCTAssertEqual(CO2CatchUp.waitingForLog(sessions, sensorID: "Aranet4 2A7F1")?.id, other.id)
        XCTAssertNil(CO2CatchUp.waitingForLog([read, running], sensorID: sensor))
    }

    func testTheWaitingLogLineSaysItComesInByItself() {
        XCTAssertEqual(CO2SessionText.logWaits(session: session(), now: at(10), timeZone: utc), "Bring the iPad near the sensor and open this room by Mon, Jan 18 at 8:00 PM, so the app can copy this reading's minutes from the sensor.")
    }

    // MARK: The other words

    func testTheWordsOfTheForm() {
        XCTAssertEqual(CO2SessionText.airFooter, "Say who was there and when that changed. It's for a closed-off room: in an open area, the scan's size isn't all the air.")
        XCTAssertEqual(CO2SessionText.height, "Meters from the floor")
        XCTAssertEqual(CO2SessionText.notes, "Anything about this reading")
        XCTAssertEqual(CO2SessionText.peopleLabel(1), "1 person")
        XCTAssertEqual(CO2SessionText.peopleLabel(20), "20 people")
        XCTAssertEqual(CO2SessionText.peopleLabel(0), "0 people")
    }

    func testThePlaceFooterIsTrueToTheRoom() {
        XCTAssertEqual(CO2SessionText.placeFooter(canPlaceWithCamera: false, hasRoomSize: false), "Scan the room first to mark the sensor's place and get the air exchange.")
        XCTAssertEqual(CO2SessionText.placeFooter(canPlaceWithCamera: false, hasRoomSize: true), "Mark the sensor's place after a new scan of this room.")
        XCTAssertEqual(CO2SessionText.placeFooter(canPlaceWithCamera: true, hasRoomSize: true), CO2SessionText.placeFooter)
    }

    func testEveryNewTextIsInTheList() {
        let texts = CO2SessionText.allTexts
        for text in [CO2SessionText.runningAway, CO2SessionText.airStale, CO2SessionText.shadedNote, CO2SessionText.outdoorAir, CO2SessionText.airChangedMark,
                     CO2SessionText.whyNotScan, CO2SessionText.whyNotBarelyMoved(swingPPM: 32), CO2SessionText.airNeedsLongerStretch] {
            XCTAssertTrue(texts.contains(text), text)
        }
        XCTAssertFalse(texts.contains { $0.contains("\u{2014}") })
    }

    func testTheCaimiraDisclosuresAreUnchanged() {
        XCTAssertEqual(CO2SessionText.airModelFooter, "Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app.")
        XCTAssertEqual(CO2SessionText.betaLines.count, 5)
        XCTAssertTrue(CO2SessionText.betaCERNSays.hasPrefix("CERN says CAiMIRA hasn't been reviewed"))
    }
}
