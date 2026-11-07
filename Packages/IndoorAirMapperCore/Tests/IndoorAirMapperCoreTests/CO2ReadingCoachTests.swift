import XCTest
@testable import IndoorAirMapperCore

/// The owner's request: the fresh air fit often refused after the reading ended, too late to do anything.
/// The running page now says what the reading still needs. Every number here comes from the fit's own rules.
final class CO2ReadingCoachTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let sensor = "Aranet4 12345"
    private let settle = CO2SessionRules.settleMinutes
    private var neededMinutes: Int { Int(CO2AirRules.minimumHours * 60) }
    private var swing: Int { Int(CO2AirRules.minimumSwingPPM) }
    /// A CO2 too steady to count as moved, that a check for a stuck sensor won't flag.
    private func steady(_ minute: Int) -> Int { 600 + (minute % 4) * 3 }

    private func reading(_ minute: Int, _ ppm: Int) -> CO2Reading {
        CO2Reading(time: start.addingTimeInterval(Double(minute) * 60), co2PPM: ppm, temperatureCelsius: 21 + Double(minute % 2) * 0.1,
                   humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .live)
    }

    /// The page's minutes for a session that has run for `run` minutes, a reading each `every` minutes.
    private func minutes(run: Int, every: Int = 1, ppm: (Int) -> Int) -> [CO2SessionMinute] {
        let readings = stride(from: 0, to: run, by: every).map { reading($0, ppm($0)) }
        return CO2SessionRules.minutes(start: start, stop: start.addingTimeInterval(Double(run) * 60), sensorID: sensor, readings: readings)
    }

    /// Enough minutes for the fit's length: the last kept minute is `neededMinutes` after the first.
    private var firstLongEnough: Int { settle + neededMinutes + 1 }

    // MARK: Too soon

    func testNoMinutesAtAllIsTooSoon() {
        XCTAssertEqual(CO2ReadingCoach.look(minutes: [], volumeCubicMeters: 75), .tooSoon)
    }

    func testTheFirstMinutesSayNothing() {
        XCTAssertEqual(CO2ReadingCoach.look(minutes: minutes(run: 3, ppm: steady), volumeCubicMeters: 75), .tooSoon)
        XCTAssertNil(CO2NextSteps.make(session: CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: ""),
                                       now: start.addingTimeInterval(180), look: .tooSoon).lead)
    }

    func testOnlySettlingMinutesAreTooSoonHoweverMuchTheyMoved() {
        let settling = minutes(run: settle) { 600 + $0 * 40 }
        XCTAssertTrue(settling.allSatisfy { !$0.isKept })
        XCTAssertEqual(CO2ReadingCoach.look(minutes: settling, volumeCubicMeters: 75), .tooSoon)
    }

    func testAMinuteShortOfTheFitsLengthIsTooSoonEvenIfCO2Moved() {
        let short = minutes(run: firstLongEnough - 1) { 600 + $0 * 20 }
        XCTAssertEqual(CO2ReadingCoach.look(minutes: short, volumeCubicMeters: 75), .tooSoon)
    }

    /// The app was closed: the time has passed but the minutes aren't in yet, so it has nothing to go on.
    /// The log read on coming back to the front fills them, and the look changes.
    func testALongReadingWhoseMinutesArentInYetIsTooSoonUntilTheLogComesIn() {
        let start = self.start
        let seenBeforeClosing = (0..<10).map { reading($0, steady($0)) }
        let stop = start.addingTimeInterval(120 * 60)
        let before = CO2SessionRules.minutes(start: start, stop: stop, sensorID: sensor, readings: seenBeforeClosing)
        XCTAssertEqual(CO2ReadingCoach.look(minutes: before, volumeCubicMeters: 75), .tooSoon)
        let log = (0..<120).map { reading($0, steady($0)) }
        let after = CO2SessionRules.minutes(start: start, stop: stop, sensorID: sensor, readings: seenBeforeClosing + log)
        XCTAssertEqual(CO2ReadingCoach.look(minutes: after, volumeCubicMeters: 75), .needsEmptyRoom)
    }

    /// The fit wants readings as well as length, so a sensor logging every 5 minutes takes longer.
    func testASlowSensorIsTooSoonUntilItHasTheReadingsTheFitNeeds() {
        let longEnoughButFew = minutes(run: firstLongEnough + 5, every: 5, ppm: steady)
        XCTAssertLessThan(longEnoughButFew.filter(\.isKept).count, 2 * CO2AirRules.readingsPerFittedValue)
        XCTAssertEqual(CO2ReadingCoach.look(minutes: longEnoughButFew, volumeCubicMeters: 75), .tooSoon)
        let enough = minutes(run: settle + 11 * 5 + 1, every: 5, ppm: steady)
        XCTAssertEqual(enough.filter(\.isKept).count, 2 * CO2AirRules.readingsPerFittedValue)
        XCTAssertEqual(CO2ReadingCoach.look(minutes: enough, volumeCubicMeters: 75), .needsEmptyRoom)
    }

    // MARK: Long enough, never fell in an empty room (build 84: the free-background method decides)

    func testLongEnoughWithAFlatLineSaysSo() {
        XCTAssertEqual(CO2ReadingCoach.look(minutes: minutes(run: firstLongEnough, ppm: steady), volumeCubicMeters: 75), .needsEmptyRoom)
    }

    func testJustUnderTheFitsSwingNeedsAnEmptyRoom() {
        let half = firstLongEnough / 2 + settle
        let run = minutes(run: firstLongEnough + 10) { $0 < half ? 600 : 600 + self.swing - 1 }
        XCTAssertEqual(CO2ReadingCoach.look(minutes: run, volumeCubicMeters: 75), .needsEmptyRoom)
    }

    func testMovingOnlyDuringTheSettleDoesntCount() {
        let run = minutes(run: firstLongEnough) { $0 < self.settle ? 1500 : self.steady($0) }
        XCTAssertEqual(CO2ReadingCoach.look(minutes: run, volumeCubicMeters: 75), .needsEmptyRoom)
    }

    func testOneOddReadingDoesntCountAsMoved() {
        let run = minutes(run: firstLongEnough + 10) { $0 == 20 ? 1400 : self.steady($0) }
        XCTAssertEqual(CO2ReadingCoach.look(minutes: run, volumeCubicMeters: 75), .needsEmptyRoom)
    }

    // MARK: Long enough, moved (build 84: moving is no longer enough)

    /// The older rule called these enough. A rise, however big, can't separate the rate from the incoming air.
    func testARiseOfTheFitsSwingStillNeedsAnEmptyRoom() {
        let half = firstLongEnough / 2 + settle
        let run = minutes(run: firstLongEnough + 10) { $0 < half ? 600 : 600 + self.swing }
        XCTAssertEqual(CO2ReadingCoach.look(minutes: run, volumeCubicMeters: 75), .needsEmptyRoom)
        XCTAssertEqual(CO2ReadingCoach.look(minutes: minutes(run: firstLongEnough) { 600 + $0 * 10 }, volumeCubicMeters: 75), .needsEmptyRoom)
    }

    /// Half an hour of a fall is too little of it for the method.
    func testAShortFallIsNotEnoughYet() {
        XCTAssertNotEqual(CO2ReadingCoach.look(minutes: minutes(run: firstLongEnough) { 1400 - $0 * 10 }, volumeCubicMeters: 75), .canTry)
    }

    // MARK: Agreeing with the fit

    /// The look's length is the fit's length: each side of the look's line, the fit agrees about the length.
    func testTheLookAndTheFitAgreeAboutTooFewReadings() throws {
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)])
        let session = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "")
        let short = minutes(run: firstLongEnough - 1) { 600 + $0 * 20 }
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session, minutes: short, air: air, volumeCubicMeters: 60)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .tooFewReadings)
        }
        let longEnough = minutes(run: firstLongEnough) { 600 + $0 * 20 }
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session, minutes: longEnough, air: air, volumeCubicMeters: 60)) {
            XCTAssertNotEqual($0 as? CO2AirRules.Refusal, .tooFewReadings)
        }
    }

    /// A flat line is refused by the fit for the same reason the look gives.
    func testTheLookAndTheFitAgreeAboutAFlatLine() throws {
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)])
        let session = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "")
        let flat = minutes(run: firstLongEnough + 30, ppm: steady)
        XCTAssertEqual(CO2ReadingCoach.look(minutes: flat, volumeCubicMeters: 75), .needsEmptyRoom)
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session, minutes: flat, air: air, volumeCubicMeters: 60)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .tooLittleChange)
        }
    }

    /// While it runs nobody has said who's in the room, and the look doesn't wait for that. A rise that the older
    /// look passed is no longer enough (build 84), and the fit refuses it too.
    func testPeopleNotKnownYetDontChangeTheLookAndARiseIsNotEnough() {
        let moved = minutes(run: firstLongEnough + 30) { 600 + $0 * 10 }
        XCTAssertEqual(CO2ReadingCoach.look(minutes: moved, volumeCubicMeters: 75), .needsEmptyRoom)
        let session = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "")
        XCTAssertNil(session.air)
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session, minutes: moved, air: CO2SessionAir(peopleChanges: []), volumeCubicMeters: 60)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .noPeople)
        }
    }

    /// The CO2 rises plenty with the same people all along, and the fit can't tell the air from the breathing.
    /// Build 84: the look now sees it coming and asks for an emptied room.
    func testARiseWithTheSamePeopleNeedsAnEmptyRoomAndTheFitRefusesToo() throws {
        let count = 120
        let end = Double(count - 1) / 60
        let times = (0..<count).map { Double($0) / 60 }
        let occupancy = try Caimira.IntPiecewiseConstant(transitionTimes: [0, end], values: [6])
        let model = try Caimira.CO2DataModel(volume: 60, occupancy: occupancy, ventilationTransitionTimes: [0, end], times: times,
                                             concentrations: times.map { _ in 0 }, startConcentration: 500)
        let curve = model.predicted(exhalationRate: 0.5, airChanges: [0.2])
        let rise = minutes(run: count) { Int(curve[$0].rounded()) }
        XCTAssertEqual(CO2ReadingCoach.look(minutes: rise, volumeCubicMeters: 75), .needsEmptyRoom)
        let session = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "")
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 6)])
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session, minutes: rise, air: air, volumeCubicMeters: 60)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .tooLittleChange)
        }
    }

    // MARK: The words

    func testTheLines() {
        XCTAssertEqual(CO2SessionText.coachNeedsEmptyRoom, "CO2 hasn't fallen in an empty room yet, so the app can't work out the air exchange.")
        XCTAssertEqual(CO2SessionText.coachFallUnderWay, "CO2 is falling, so if everyone has left, the app needs about 2 hours of it to work out the air exchange.")
        XCTAssertEqual(CO2SessionText.nextEnough, "If everyone had left when CO2 fell, there's enough for the air exchange.")
    }

    func testTheLinesArentAPromiseAndSayNothingAboutRisk() {
        let lines = [CO2SessionText.coachNeedsEmptyRoom, CO2SessionText.coachFallUnderWay, CO2SessionText.coachFallNeedsALittleLonger, CO2SessionText.nextEnough]
        for line in lines {
            let lower = line.lowercased()
            for word in ["risk", "infect", "virus", "safe", "will work", "guarantee", "tracking", "frame", "coordinate", "relocalize", "features", "\u{2014}"] {
                XCTAssertFalse(lower.contains(word), "\(word) in \(line)")
            }
            XCTAssertTrue(CO2SessionText.allTexts.contains(line), line)
        }
    }

    func testEachLineHasItsMessageAndKind() {
        XCTAssertEqual(AppMessage.roomCO2BarelyMoved.texts, [CO2SessionText.coachNeedsEmptyRoom, CO2SessionText.coachFallUnderWay, CO2SessionText.coachFallNeedsALittleLonger])
        XCTAssertEqual(AppMessage.roomCO2BarelyMoved.kind, .shouldKnow)
        XCTAssertFalse(AppMessage.roomCO2Page.texts.contains(CO2SessionText.coachNeedsEmptyRoom))
        XCTAssertTrue(AppMessage.roomCO2Page.texts.contains(CO2SessionText.nextEnough))
    }
}
