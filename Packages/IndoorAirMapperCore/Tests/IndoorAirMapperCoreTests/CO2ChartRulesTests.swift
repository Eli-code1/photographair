import XCTest
@testable import IndoorAirMapperCore

/// Build 78's design review: what the CO2 chart draws, worked out in the package.
final class CO2ChartRulesTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let sensor = "Aranet4 12345"

    private func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }

    private func minute(_ index: Int, ppm: Int? = 600, flags: Set<CO2MinuteFlag> = []) -> CO2SessionMinute {
        let reading = ppm.map { CO2Reading(time: at(Double(index)), co2PPM: $0, temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .history) }
        return CO2SessionMinute(index: index, start: at(Double(index)), reading: reading, flags: flags)
    }

    // MARK: The line

    func testTheLineSplitsAtAGap() {
        let minutes = [minute(0), minute(1), minute(2, ppm: nil, flags: [.gap]), minute(3), minute(4, ppm: nil, flags: [.gap]), minute(5), minute(6)]
        let lines = CO2ChartRules.lines(minutes)
        XCTAssertEqual(lines.map(\.count), [2, 1, 2])
        XCTAssertEqual(lines[0][0].time, at(0.5))
        XCTAssertEqual(lines[0][0].ppm, 600)
    }

    func testNoReadingsNoLines() {
        XCTAssertEqual(CO2ChartRules.lines([minute(0, ppm: nil, flags: [.gap])]).count, 0)
    }

    // MARK: The scale

    // Build 82 (the owner): "scale the CO2 graph properly, cause right now it's hard to see much of a change given
    // the scale used." The scale fits the readings, no longer stretched down to 400 and up to 800.

    func testAFlatRoomLooksFlat() {
        // At least 200 ppm tall, so a 12 ppm wiggle stays a wiggle.
        XCTAssertEqual(CO2ChartRules.yDomain(ppm: [600, 612]), 500...700)
        XCTAssertEqual(CO2ChartRules.yDomain(ppm: [610, 622]), 500...700)
        XCTAssertEqual(CO2ChartRules.yDomain(ppm: []), 400...800)
    }

    func testTheScaleFitsTheReadingsRoundedToFifty() {
        XCTAssertEqual(CO2ChartRules.yDomain(ppm: [900, 1100]), 850...1150)
        XCTAssertEqual(CO2ChartRules.yDomain(ppm: [500, 1310]), 400...1400)
        XCTAssertEqual(CO2ChartRules.yDomain(ppm: [420, 480]), 350...550)
    }

    func testTheChangeFillsMostOfTheHeight() {
        for (low, high) in [(900, 1100), (500, 1310), (650, 1000), (1200, 1500)] {
            let domain = CO2ChartRules.yDomain(ppm: [low, high])
            let share = Double(high - low) / Double(domain.upperBound - domain.lowerBound)
            XCTAssertGreaterThanOrEqual(share, 0.6, "\(low) to \(high) in \(domain)")
        }
    }

    func testTheScaleNeverGoesBelowZero() {
        XCTAssertEqual(CO2ChartRules.yDomain(ppm: [5, 20]), 0...200)
    }

    func testTheOutdoorLineShowsOnlyInsideTheScale() {
        XCTAssertTrue(CO2ChartRules.showsOutdoorLine(in: 400...800))
        XCTAssertFalse(CO2ChartRules.showsOutdoorLine(in: 850...1150))
    }

    func testTheOutdoorLineIsTheModelsOwn() {
        XCTAssertEqual(CO2ChartRules.outdoorPPM, Caimira.CO2DataModel.atmosphereConcentration)
        XCTAssertEqual(CO2SessionText.outdoorAir, "Outdoor air (about 440)")
    }

    // MARK: The outdoor air caption

    /// The build 97 walk: on the demo's finished reading the caption at the far end sat on the curve, which settles near
    /// outdoor air. It goes where the curve stays farthest above the dashed line.
    func testTheOutdoorCaptionGoesWhereTheCurveIsFarFromTheLine() throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let demo = try XCTUnwrap(DemoClassroom.co2Reading(for: DemoClassroom.make(now: now), now: now))
        let session = demo.session
        let stop = try XCTUnwrap(session.stoppedAt)
        let minutes = CO2SessionRules.minutes(start: session.startedAt, stop: stop, sensorID: session.sensorID, readings: demo.readings)
        let domain = CO2ChartRules.pastDomain(start: session.startedAt, stop: stop)
        let place = CO2ChartRules.outdoorLabelPlace(lines: CO2ChartRules.lines(minutes), domain: domain)
        XCTAssertNotEqual(place, .trailing, "the demo's curve ends near outdoor air")
        // Where the caption sits, the curve stays well above the line (more than a tenth of the scale).
        let scale = CO2ChartRules.yDomain(ppm: minutes.compactMap { $0.reading?.co2PPM })
        XCTAssertGreaterThan(CO2ChartRules.outdoorLabelClearance(lines: CO2ChartRules.lines(minutes), domain: domain, place: place),
                             Double(scale.upperBound - scale.lowerBound) / 10)
    }

    func testTheOutdoorCaptionStaysAtTheFarEndWhenTheCurveIsHighThere() {
        // Starts near outdoor air, rises and stays high: the far end is clear.
        let minutes = (0..<120).map { minute($0, ppm: $0 < 40 ? 460 : 1_200) }
        let domain = CO2ChartRules.pastDomain(start: at(0), stop: at(120))
        XCTAssertEqual(CO2ChartRules.outdoorLabelPlace(lines: CO2ChartRules.lines(minutes), domain: domain), .trailing)
    }

    func testAPlaceWithNoReadingsOrACurveBelowTheLineIsClear() {
        // High at the start, near the line in the middle, below the line at the end: the far end is clear.
        let minutes = (0..<120).map { minute($0, ppm: $0 < 40 ? 1_200 : ($0 < 70 ? 450 : 400)) }
        let domain = CO2ChartRules.pastDomain(start: at(0), stop: at(120))
        XCTAssertEqual(CO2ChartRules.outdoorLabelPlace(lines: CO2ChartRules.lines(minutes), domain: domain), .trailing)
        // A running reading's chart reaches past its last minute: the empty far end is clear.
        let running = CO2ChartRules.runningDomain(start: at(0), now: at(30))
        XCTAssertEqual(CO2ChartRules.outdoorLabelPlace(lines: CO2ChartRules.lines(Array(minutes.prefix(30))), domain: running), .trailing)
    }

    // MARK: The time axis

    func testTheStrideGrowsWithTheLength() {
        XCTAssertEqual(CO2ChartRules.ticks(hours: 0.1), .minutes(2))
        XCTAssertEqual(CO2ChartRules.ticks(hours: 0.5), .minutes(10))
        XCTAssertEqual(CO2ChartRules.ticks(hours: 0.75), .minutes(10))
        XCTAssertEqual(CO2ChartRules.ticks(hours: 1), .minutes(30))
        XCTAssertEqual(CO2ChartRules.ticks(hours: 3), .minutes(30))
        XCTAssertEqual(CO2ChartRules.ticks(hours: 4), .minutes(120))
        XCTAssertEqual(CO2ChartRules.ticks(hours: 12), .minutes(120))
        // A day tick alone would leave a 13 hour reading with one label, or none.
        XCTAssertEqual(CO2ChartRules.ticks(hours: 13), .minutes(360))
        XCTAssertEqual(CO2ChartRules.ticks(hours: 48), .minutes(360))
        XCTAssertEqual(CO2ChartRules.ticks(hours: 72), .days)
    }

    /// Labels on round times of the clock, none on the very edge unless it is one.
    func testTheTicksFallOnRoundTimes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // Starts at 8:02 and runs for an hour.
        XCTAssertEqual(CO2ChartRules.tickTimes(domain: at(2)...at(62), calendar: calendar), [at(30), at(60)])
        // 8:00 to 8:18.
        XCTAssertEqual(CO2ChartRules.tickTimes(domain: start...at(18), calendar: calendar), [start, at(10)])
        // Three days from 8:00 on Friday: each midnight.
        let midnight = at(16 * 60)
        XCTAssertEqual(CO2ChartRules.tickTimes(domain: start...at(3 * 24 * 60), calendar: calendar), [midnight, midnight.addingTimeInterval(86400), midnight.addingTimeInterval(2 * 86400)])
    }

    /// Audit SENS-9: on the morning the clocks go forward, the 2 and 6 hour labels moved off the round hours.
    func testHourLabelsStayOnRoundHoursOnADayTheClocksChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Chicago"))
        // 2027-03-14: the clocks go from 2:00 to 3:00.
        let from = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 3, minute: 10)))
        let to = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 12, minute: 30)))
        let ticks = CO2ChartRules.tickTimes(domain: from...to, calendar: calendar)
        XCTAssertFalse(ticks.isEmpty)
        for tick in ticks {
            let parts = calendar.dateComponents([.hour, .minute], from: tick)
            XCTAssertEqual(parts.minute, 0)
            XCTAssertEqual((parts.hour ?? 1) % 2, 0, "\(parts)")
        }
        let longer = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 15, hour: 2)))
        for tick in CO2ChartRules.tickTimes(domain: from...longer, calendar: calendar) {
            XCTAssertEqual((calendar.component(.hour, from: tick)) % 6, 0)
        }
    }

    func testARunningChartShowsAtLeastHalfAnHour() {
        XCTAssertEqual(CO2ChartRules.runningDomain(start: start, now: at(2)), start...at(30))
        XCTAssertEqual(CO2ChartRules.runningDomain(start: start, now: at(90)), start...at(90))
        XCTAssertEqual(CO2ChartRules.runningDomain(start: start, now: at(-1)), start...at(30))
    }

    func testThePastDomainIsTheReading() {
        XCTAssertEqual(CO2ChartRules.pastDomain(start: start, stop: at(18)), start...at(18))
        XCTAssertEqual(CO2ChartRules.pastDomain(start: start, stop: start), start...at(1), "never empty")
    }

    func testTheWeekdayShowsOnlyAcrossDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertFalse(CO2ChartRules.spansDays(start...at(60), calendar: calendar))
        XCTAssertTrue(CO2ChartRules.spansDays(start...at(960), calendar: calendar))
    }

    // MARK: Shading

    func testNeighboursMergeIntoOneShade() {
        let minutes = [minute(0, flags: [.settling]), minute(1, flags: [.settling]), minute(2), minute(3, flags: [.breath]), minute(4, flags: [.breath]), minute(5), minute(6)]
        let shades = CO2ChartRules.shades(minutes, running: false, domain: start...at(7))
        XCTAssertEqual(shades.count, 2)
        XCTAssertEqual(shades[0].start, at(0))
        XCTAssertEqual(shades[0].end, at(2))
        XCTAssertNil(shades[0].reason, "settling is never named on a screen")
        XCTAssertEqual(shades[1].start, at(3))
        XCTAssertEqual(shades[1].end, at(5))
        XCTAssertEqual(shades[1].reason, "Breath")
    }

    func testAMergedShadeNamesEachReasonOnce() {
        let minutes = [minute(0, flags: [.settling]), minute(1, flags: [.moved]), minute(2, flags: [.breath]), minute(3, flags: [.moved])] + (4..<40).map { minute($0) }
        let shades = CO2ChartRules.shades(minutes, running: false, domain: start...at(40))
        XCTAssertEqual(shades.count, 1)
        XCTAssertEqual(shades[0].reason, "Moved, Breath")
    }

    func testARunningChartHasNoMissingMinutes() {
        let minutes = [minute(0, flags: [.settling, .gap]), minute(1, ppm: nil, flags: [.gap]), minute(2, ppm: nil, flags: [.gap]), minute(3)]
        let past = CO2ChartRules.shades(minutes, running: false, domain: start...at(4))
        XCTAssertEqual(past.count, 1)
        XCTAssertEqual(past[0].end, at(3))
        XCTAssertEqual(past[0].reason, "Missing")
        let running = CO2ChartRules.shades(minutes, running: true, domain: start...at(30))
        XCTAssertEqual(running.count, 1)
        XCTAssertEqual(running[0].end, at(1), "only the first minutes, unnamed")
        XCTAssertNil(running[0].reason)
    }

    func testANarrowShadeHasNoWordsAndStaysVisible() {
        let days3 = at(3 * 24 * 60)
        let shades = CO2ChartRules.shades([minute(100, flags: [.breath])], running: false, domain: start...days3)
        XCTAssertEqual(shades.count, 1)
        XCTAssertFalse(shades[0].showsReason)
        let width = shades[0].end.timeIntervalSince(shades[0].start) / days3.timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(width, CO2ChartRules.thinnestShadeShare)
    }

    func testAWideShadeShowsItsWordsFromAboutSixPercent() {
        let wide = CO2ChartRules.shades([minute(0, flags: [.breath]), minute(1, flags: [.breath]), minute(2, flags: [.breath])], running: false, domain: start...at(50))
        XCTAssertTrue(wide[0].showsReason)
        let narrow = CO2ChartRules.shades([minute(0, flags: [.breath]), minute(1, flags: [.breath])], running: false, domain: start...at(50))
        XCTAssertFalse(narrow[0].showsReason)
    }

    // MARK: Being away

    func testAwayAfterFiveMinutesWithNoReading() {
        let minutes = [minute(0), minute(1), minute(2, ppm: nil, flags: [.gap])]
        XCTAssertFalse(CO2ChartRules.isAway(minutes: minutes, start: start, now: at(5)))
        XCTAssertTrue(CO2ChartRules.isAway(minutes: minutes, start: start, now: at(6.5)))
        XCTAssertFalse(CO2ChartRules.isAway(minutes: [], start: start, now: at(4)))
        XCTAssertTrue(CO2ChartRules.isAway(minutes: [], start: start, now: at(6)))
    }

    // MARK: Marks

    private func marks(people: [(Double, Int)] = [], air: [Double] = [], domain: ClosedRange<Date>? = nil) -> [CO2ChartRules.Mark] {
        CO2ChartRules.marks(peopleChanges: people.map { .init(at: at($0.0), people: $0.1) }, airChangedAt: air.map(at), domain: domain ?? start...at(100))
    }

    func testAMarkAtEachChange() {
        let result = marks(people: [(20, 20), (50, 0)], air: [80])
        XCTAssertEqual(result.map(\.time), [at(20), at(50), at(80)])
        XCTAssertEqual(result.map(\.label), ["20 people", "0 people", "Air changed"])
    }

    func testAMarkOutsideTheReadingIsLeftOut() {
        XCTAssertEqual(marks(people: [(0, 2), (120, 0)], air: [-3]).count, 0)
    }

    /// Two labels that would sit on each other share one.
    func testLabelsThatWouldOverlapShareOne() {
        let result = marks(people: [(20, 0)], air: [22, 60])
        XCTAssertEqual(result.map(\.time), [at(20), at(22), at(60)])
        XCTAssertEqual(result.map(\.label), ["0 people, Air changed", nil, "Air changed"])
    }
}
