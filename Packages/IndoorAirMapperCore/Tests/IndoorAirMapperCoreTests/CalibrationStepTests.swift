import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task b93: the sensor-step rule judged against the local trend (I5), a small return just after a step (S1), and only
/// the steps after a fall's start (S2). Every curve is made up from the one-room mass balance with the package's
/// Aranet4-like noise (`AirExchangeSyntheticReadings`); none is a real room's. The gate's seeds start at
/// `B93_SEED_OFFSET` (940,000 when unset), which no run used while the rule was built: it was built on a Python port with
/// its own random numbers and on seeds from 500,000. (An earlier version of the rule was gated once on 930,000; see the
/// task's report.)
final class CalibrationStepTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }

    /// The full gates (200 seeds a row, every S1 case, 60 seeds a noise kind) take about 55 minutes in a debug build, so
    /// they run only with `CO2_FULL_GATES=1`; by default a quick version runs, with fewer seeds and its bars scaled to
    /// them (task b93's ruling). The full gates' numbers are in the task's report.
    private var full: Bool { ProcessInfo.processInfo.environment["CO2_FULL_GATES"] == "1" }

    private var seedOffset: UInt64 {
        ProcessInfo.processInfo.environment["B93_SEED_OFFSET"].flatMap(UInt64.init) ?? 940_000
    }

    /// One reading a minute from the clean curve, with independent noise or noise that carries 0.5.
    private func readings(_ clean: [Double], seed: UInt64, correlation: Double) -> [AirExchangeReading] {
        var noise = AirExchangeSyntheticReadings(seed: seed, correlation: correlation)
        return clean.indices.map { AirExchangeReading(time: at(Double($0)), ppm: noise.noisy(clean[$0]), temperatureCelsius: 20) }
    }

    // MARK: I5: no false step inside a smooth curve

    /// The review's rows: 3 hours of a clean fall from 600 ppm plus the excess, or 20 flat minutes then a rise.
    private var smoothRows: [(name: String, clean: [Double])] {
        var rows: [(name: String, clean: [Double])] = []
        rows.append(("fall at 0.5 an hour from 1,000 ppm", (0..<180).map { 600 + 1_000 * exp(-0.5 * Double($0) / 60) }))
        rows.append(("fall at 0.5 an hour from 1,500 ppm", (0..<180).map { 600 + 1_500 * exp(-0.5 * Double($0) / 60) }))
        for excess in [600.0, 1_000, 1_500] {
            rows.append(("fall at 1 an hour from \(Int(excess)) ppm", (0..<180).map { 600 + excess * exp(-1 * Double($0) / 60) }))
        }
        rows.append(("rise at 1 an hour toward 1,000 ppm more", [Double](repeating: 600, count: 20) + (0..<180).map { 600 + 1_000 * (1 - exp(-1 * Double($0) / 60)) }))
        return rows
    }

    /// Steeper curves the gate doesn't hold, printed for the report: a fast fall and a fast rise.
    private var steeperRows: [(name: String, clean: [Double])] {
        [("fall at 2 an hour from 1,500 ppm", (0..<180).map { 600 + 1_500 * exp(-2 * Double($0) / 60) }),
         ("fall at 3 an hour from 1,500 ppm", (0..<180).map { 600 + 1_500 * exp(-3 * Double($0) / 60) }),
         ("fall at 0.3 an hour from 600 ppm", (0..<180).map { 600 + 600 * exp(-0.3 * Double($0) / 60) }),
         ("rise at 2 an hour toward 1,500 ppm more", [Double](repeating: 600, count: 20) + (0..<180).map { 600 + 1_500 * (1 - exp(-2 * Double($0) / 60)) })]
    }

    private func falseSteps(_ clean: [Double], correlation: Double, seeds: Int, rule: ([AirExchangeReading]) -> [AirExchangeSetAside]) -> Int {
        (0..<seeds).filter { seed in
            !rule(readings(clean, seed: seedOffset &+ UInt64(seed) &+ (correlation > 0 ? 50_000 : 0), correlation: correlation)).isEmpty
        }.count
    }

    /// The gate: at most 2 percent of stretches with a false step, in every row, for each noise kind (200 seeds each).
    /// Quick: the gate's rows only, 40 seeds each, at most 1 false step in 40.
    func testNoFalseStepInsideASmoothCurve() {
        let seeds = full ? 200 : 40
        for row in smoothRows + (full ? steeperRows : []) {
            for correlation in [0.0, 0.5] {
                let now = falseSteps(row.clean, correlation: correlation, seeds: seeds) { AirExchangeScreening.calibrationSteps($0, intervalSeconds: 60) }
                let before = falseSteps(row.clean, correlation: correlation, seeds: seeds) { CalibrationStepReference.calibrationSteps($0) }
                print(String(format: "B93 I5 | %@ | carry %.1f | false steps: build 84 %d of %d, b93 %d of %d |", row.name, correlation, before, seeds, now, seeds))
                if smoothRows.contains(where: { $0.name == row.name }) {
                    XCTAssertLessThanOrEqual(now, full ? 4 : 1, "\(row.name), carry \(correlation)")
                }
            }
        }
    }

    /// Real steps of +40, +70 and -60 ppm at minute 120, on a flat 800 ppm and in the middle of a fall at 0.5 an hour
    /// from 450 ppm above 700 (the fix round 2 tests' fall): found (a step that ends within 2 minutes of it) at least as
    /// often as build 84's rule found them, for each noise kind (200 seeds each). Quick: 20 seeds each, and at most one
    /// seed fewer than build 84, since one seed in 20 is chance at the closest cells (the full gate: 194 against 192 and
    /// 182 against 166 with carried noise).
    func testRealStepsAreFoundAtLeastAsOftenAsBuild84FoundThem() {
        let seeds = full ? 200 : 20
        for size in [40.0, 70, -60] {
            for (name, base) in [("flat 800 ppm", { (_: Double) in 800.0 }), ("fall at 0.5 an hour", { (minute: Double) in 700 + 450 * exp(-0.5 * minute / 60) })] {
                let clean = (0..<360).map { base(Double($0)) + ($0 >= 120 ? size : 0) }
                for correlation in [0.0, 0.5] {
                    var now = 0, before = 0
                    for seed in 0..<seeds {
                        let read = readings(clean, seed: seedOffset &+ 100_000 &+ UInt64(seed) &+ (correlation > 0 ? 50_000 : 0), correlation: correlation)
                        func found(_ steps: [AirExchangeSetAside]) -> Bool { steps.contains { abs($0.end.timeIntervalSince(at(120))) <= 120 } }
                        if found(AirExchangeScreening.calibrationSteps(read, intervalSeconds: 60)) { now += 1 }
                        if found(CalibrationStepReference.calibrationSteps(read)) { before += 1 }
                    }
                    print(String(format: "B93 I5 real | %+.0f ppm, %@ | carry %.1f | found: build 84 %d of %d, b93 %d of %d |", size, name, correlation, before, seeds, now, seeds))
                    XCTAssertGreaterThanOrEqual(now, before - (full ? 0 : 1), "\(Int(size)) ppm, \(name), carry \(correlation)")
                }
            }
        }
    }

    /// The 150 ppm step of the screening's own test, at the end of a reading as the running page sees it. Build 84 found
    /// it once 5 readings followed it; the line through a side that short is too loose to tell a step from a bend, so
    /// now it takes a few more (printed for the report), and never 4.
    func testAStepAtTheEndOfAReadingIsFoundOnceAFewReadingsFollowIt() {
        var synthetic = AirExchangeSyntheticReadings(seed: 9)
        let whole = synthetic.readings(minutes: 120, missing: 0) { minute in minute < 60 ? 880 : 730 }
        let stepAt = AirExchangeSyntheticReadings.origin.addingTimeInterval(3_600)
        func found(after count: Int) -> Bool {
            AirExchangeScreening.calibrationSteps(Array(whole.prefix(60 + count)), intervalSeconds: 60).contains { $0.end == stepAt }
        }
        XCTAssertFalse(found(after: 4), "4 readings after it")
        let needed = (5...60).first { found(after: $0) }
        print("B93 a 150 ppm step at the end of a reading is found once \(needed.map(String.init) ?? "never") readings follow it")
        XCTAssertLessThanOrEqual(try XCTUnwrap(needed), 15)
        XCTAssertTrue(found(after: 60), "and in the whole reading")
    }

    // MARK: S1: a small return soon after a real step

    /// 0.5 an hour from 450 ppm above 700 for 6 hours, a step at minute 240, then people back without a mark: a return
    /// that rises `rise` ppm in an hour (the re-review 2's probe shape).
    private func fallWithStepAndReturn(step: Double, backAt: Int, rise: Double) -> [Double] {
        let reach = rise / (1 - exp(-0.5))
        return (0..<360).map { minute in
            let fall = 700 + 450 * exp(-0.5 * Double(minute) / 60)
            let stepped = minute >= 240 ? step : 0
            let back = minute >= backAt ? reach * (1 - exp(-0.5 * Double(minute - backAt) / 60)) : 0
            return fall + stepped + back
        }
    }

    private let room = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 2, monitorNearPeople: false)

    private struct Cuts {
        var late = 0, none = 0, readings = 0
        /// Where the fall ended, in minutes after the return began, for each reading where it ended.
        var offsets: [Double] = []
        var medianOffset: Double { offsets.isEmpty ? .nan : offsets.sorted()[offsets.count / 2] }
        var rates84: [Double] = [], rates93: [Double] = []
        static func medianSize(_ errors: [Double]) -> Double {
            let sizes = errors.map(abs).sorted()
            return sizes.isEmpty ? .nan : sizes[sizes.count / 2]
        }
    }

    /// As the re-review 2 probed it: the step passed in (as if the screening found it) or as the screening finds it,
    /// 60 seeds a noise kind. Late is more than 10 minutes after the return began; the rates as the fix round 2 tests
    /// judge them, against build 84's rule on the same readings.
    private func cuts(_ clean: [Double], backAt: Int, forced: Bool, seeds: ClosedRange<UInt64> = 1...60) -> Cuts {
        var result = Cuts()
        for correlation in [0.0, 0.5] {
            for seed in seeds {
                let all = readings(clean, seed: seed &+ 9_000, correlation: correlation)
                let setAsides = AirExchangeScreening.setAsides(all, room: room)
                let kept = all.compactMap { reading -> (time: Date, ppm: Double)? in
                    guard let ppm = reading.ppm, !setAsides.contains(where: { $0.covers(reading.time) }) else { return nil }
                    return (reading.time, ppm)
                }
                let medians = CO2AirRules.runningMedians(kept.map(\.ppm))
                let steps = forced ? [at(240)] : CO2FallFinder.stepEnds(setAsides)
                result.readings += 1
                let end93 = CO2FallFinder.comeBack(after: at(0), kept: kept, medians: medians, steps: steps)
                if let end93 {
                    result.offsets.append(end93.timeIntervalSince(at(Double(backAt))) / 60)
                    if end93 > at(Double(backAt + 10)) { result.late += 1 }
                } else {
                    result.none += 1
                }
                guard !forced else { continue }
                let end84 = AirExchangeTurns.clearRiseAfterAFall(after: at(0), kept: kept, medians: medians).map { kept[$0].time }
                let result84 = AirExchangeMethod.estimate(readings: all, emptyFrom: at(0), emptyUntil: end84, room: room, screened: setAsides)
                let result93 = end93 == end84 ? result84 : AirExchangeMethod.estimate(readings: all, emptyFrom: at(0), emptyUntil: end93, room: room, screened: setAsides)
                if result84.hasRate, let found = result84.ratePerHour { result.rates84.append(found / 0.5 - 1) }
                if result93.hasRate, let found = result93.ratePerHour { result.rates93.append(found / 0.5 - 1) }
            }
        }
        return result
    }

    /// The step is passed in (as the re-review 2 forced it) and, as the reference, the same readings without the step:
    /// with the step's size taken out, the return is found as late or as often as it is with no step at all, give or
    /// take 8 of 120 readings (the step's size is read with an error of about one of its noises, which can move where a
    /// return that begins just after it is seen by a few minutes). (Fix round 1, before steps were read, ended the fall at the step itself, which is why the
    /// re-review 2 saw it never late: the step was taken for the return.) A 40 ppm return is under the upturn's 60 ppm,
    /// so it is often late or missed even with no step. Quick: a few of the returns (each test says which), 10 seeds a
    /// noise kind (20 readings), give or take 6 of 20: the full gate's 8 of 120 (about 1 in 20) plus about two standard deviations
    /// of chance between two counts out of 20 readings, so it catches a step wait coming back but not a few minutes'
    /// drift, which the full gate holds.
    private func assertCaught(_ name: String, step: Double, rise: Double, quickDelays: [Int], fullDelays: [Int] = [2, 5, 10, 20, 30],
                              file: StaticString = #filePath, line: UInt = #line) {
        let seeds: ClosedRange<UInt64> = full ? 1...60 : 1...10
        for delay in full ? fullDelays : quickDelays {
            let clean = fallWithStepAndReturn(step: step, backAt: 240 + delay, rise: rise)
            let forced = cuts(clean, backAt: 240 + delay, forced: true, seeds: seeds)
            let screened = cuts(clean, backAt: 240 + delay, forced: false, seeds: seeds)
            let noStep = cuts(fallWithStepAndReturn(step: 0, backAt: 240 + delay, rise: rise), backAt: 240 + delay, forced: false, seeds: seeds)
            let size84 = Cuts.medianSize(screened.rates84), size93 = Cuts.medianSize(screened.rates93)
            print(String(format: "B93 S1 | %@, back %d min after | step passed in: late %d, none %d of %d, ends %+.0f min | as screened: late %d, none %d | no step at all: late %d, none %d, ends %+.0f min | rates b84 %d (size %.1f%%) b93 %d (size %.1f%%) |",
                         name, delay, forced.late, forced.none, forced.readings, forced.medianOffset, screened.late, screened.none, noStep.late, noStep.none, noStep.medianOffset,
                         screened.rates84.count, size84 * 100, screened.rates93.count, size93 * 100))
            // Fix round 1 (the review's M2): where the fall ends, for a return that begins within 5 minutes of the step.
            // Build-2's wait read no return before 10 minutes after the step, so with the return 2 minutes after it the
            // median end was 8 minutes after the return began (no step: 2); levelled, it must be within 4 minutes of the
            // no-step reading's, half the wait's 8 (b93: -3 to +1). Full form only: the median of 20 readings swings too far
            // (b93's own on seeds 1 to 10 was +11 against +1 on all 60).
            if full, delay <= 5 {
                XCTAssertLessThanOrEqual(forced.medianOffset, noStep.medianOffset + 4, "\(name), \(delay) minutes after: where the fall ends", file: file, line: line)
            }
            XCTAssertLessThanOrEqual(forced.late + forced.none, noStep.late + noStep.none + (full ? 8 : 6), "\(name), \(delay) minutes after: late or never", file: file, line: line)
            // No worse than build 84's rule by the rate, as the fix round 2 tests judge it.
            XCTAssertGreaterThanOrEqual(Double(screened.rates93.count), 0.9 * Double(screened.rates84.count), "\(name), \(delay): rates", file: file, line: line)
            if !screened.rates84.isEmpty, !screened.rates93.isEmpty {
                XCTAssertLessThanOrEqual(size93, size84 + 0.02, "\(name), \(delay): size of error", file: file, line: line)
            }
        }
    }

    /// The re-review 2's case, +60 ppm then 40 ppm back, guards the rate, not the wait: build-2's code passes its late
    /// or never bar too, since a 40 ppm return is found worse with no step at all, and build-2 ended the fall at the step
    /// itself whenever step and return reached build 84's 100 ppm. Fix round 1 (the review's M2): a +30 ppm step then 60
    /// ppm back (90 together, under build 84's 100) guards the wait after a step up: build-2 read no return in the 10
    /// minutes after the step, so where the fall ends gives it away (the check in `assertCaught`); only 2 and 5 minutes
    /// after, where the wait bites. (At 30 minutes after, build 84's rule gave only 48 rates of 120, its best ones, so
    /// the fix round 2 measure, which compares the medians of two different sets, says nothing there.) Quick: 2 minutes
    /// after, each. In the quick form only the step-down test is red on build-2's code (on late or never); in the full
    /// form both are.
    func testAReturnSoonAfterAStepUpIsFound() {
        assertCaught("step +60 at 240, 40 ppm back", step: 60, rise: 40, quickDelays: [2])
        assertCaught("step +30 at 240, 60 ppm back", step: 30, rise: 60, quickDelays: [2], fullDelays: [2, 5])
    }

    /// Guards the wait after a step down; quick: 2 and 5 minutes after (the review's M2: so the guard doesn't rest on one
    /// case).
    func testASixtyPPMReturnSoonAfterAStepDownIsFound() {
        assertCaught("step -60 at 240, 60 ppm back", step: -60, rise: 60, quickDelays: [2, 5])
    }

    // MARK: S2: only steps after the fall's start count

    /// Short falls after a flat stretch with a real sensor step 10 hours before the fall: a quick drop of 150 ppm in 5
    /// minutes (a window opened for a moment) onto a flat bottom, then 90 ppm back over 30 minutes from minute 25; and
    /// 45 minutes at 2 an hour from 1,000 ppm, then 60 ppm back. The step changes nothing about where the fall ends. In
    /// fix round 2 any earlier step switched off the short-bottom noise for every later fall, so the first shape's
    /// return waited until 20 second differences of the bottom's means could be read.
    func testAStepHoursBeforeTheFallChangesNothing() {
        let leaving = 11 * 60
        func shape(rate: Double, excess: Double, fallMinutes: Double, rise: Double, riseMinutes: Double) -> [Double] {
            (0..<(leaving + Int(fallMinutes) + 60)).map { minute -> Double in
                if minute < leaving { return 700 + excess + (minute >= 60 ? 80 : 0) }
                let into = Double(minute - leaving)
                let bottom = 700 + excess * exp(-rate * fallMinutes / 60) + 80
                guard into >= fallMinutes else { return 700 + excess * exp(-rate * into / 60) + 80 }
                return bottom + rise * min((into - fallMinutes) / riseMinutes, 1)
            }
        }
        var differed = 0, compared = 0
        let drop = (0..<(leaving + 90)).map { minute -> Double in
            let stepped = minute >= 60 ? 80.0 : 0
            let into = Double(minute - leaving)
            if into < 0 { return 1_000 + stepped }
            if into < 5 { return 1_000 + stepped - 150 * into / 5 }
            return 850 + stepped + (into >= 25 ? 90 * min((into - 25) / 30, 1) : 0)
        }
        for clean in [drop, shape(rate: 2, excess: 1_000, fallMinutes: 45, rise: 60, riseMinutes: 60)] {
            for correlation in [0.0, 0.5] {
                for seed in 1...40 as ClosedRange<UInt64> {
                    let all = readings(clean, seed: seed &+ 21_000, correlation: correlation)
                    let kept = all.compactMap { reading in reading.ppm.map { (time: reading.time, ppm: $0) } }
                    let medians = CO2AirRules.runningMedians(kept.map(\.ppm))
                    let without = CO2FallFinder.comeBack(after: at(Double(leaving)), kept: kept, medians: medians, steps: [])
                    let with = CO2FallFinder.comeBack(after: at(Double(leaving)), kept: kept, medians: medians, steps: [at(60)])
                    compared += 1
                    if with != without { differed += 1 }
                }
            }
        }
        print("B93 S2 a step 10 hours before the fall: \(differed) of \(compared) readings end the fall elsewhere")
        XCTAssertEqual(differed, 0)
    }

    // MARK: The running page and the saved answer read the same steps

    /// The running page (`CO2ReadingCoach`) screens with the people while it runs; the saved answer with the form's room.
    /// Calibration steps depend on the readings only, so both find the same steps and end the fall at the same minute.
    func testTheRunningPageAndTheSavedAnswerReadTheSameSteps() throws {
        let sensor = "Aranet4 12345"
        var synthetic = AirExchangeSyntheticReadings(seed: 31)
        let leftAt = 30
        let co2 = (0..<330).map { minute -> Double in
            let fall = 700 + 450 * exp(-0.5 * Double(max(minute - leftAt, 0)) / 60)
            return synthetic.noisy(fall + (minute >= 150 ? 90 : 0) + (minute >= 260 ? 60 * (1 - exp(-Double(minute - 260) / 60)) / (1 - exp(-1)) : 0))
        }
        let raw = co2.indices.map { minute in
            CO2Reading(time: at(Double(minute)), co2PPM: Int(co2[minute]), temperatureCelsius: 21.4, humidityPercent: 40, pressureHPa: 1010, sensorID: sensor, source: .history)
        }
        let minutes = CO2SessionRules.minutes(start: start, stop: at(330), sensorID: sensor, readings: raw)
        let readings = CO2AirExchange.readings(minutes)
        let page = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 1, monitorNearPeople: true)
        let answer = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 3, monitorNearPeople: false)
        let pageSteps = CO2FallFinder.stepEnds(AirExchangeScreening.setAsides(readings, room: page))
        let answerSteps = CO2FallFinder.stepEnds(AirExchangeScreening.setAsides(readings, room: answer))
        XCTAssertFalse(pageSteps.isEmpty, "the 90 ppm step is found")
        XCTAssertEqual(pageSteps, answerSteps)
        // The page itself (fix round 1, the review's M5): `CO2ReadingCoach.assess` keeps each stretch it worked out under
        // its own end, so its memory says where the page ended the fall.
        var memory = CO2ReadingCoach.Memory()
        let assessment = CO2ReadingCoach.assess(minutes: minutes, volumeCubicMeters: 40, airChangedAt: [], monitorNearPeople: true, memory: &memory)
        let fall = try XCTUnwrap(assessment.fall, "\(assessment.look)")
        let pageBack = try XCTUnwrap(memory.results.keys.first { $0.from == fall.startedAt }?.until)
        let answerBack = CO2FallFinder.comeBack(after: fall.startedAt, minutes: minutes, room: answer)
        XCTAssertEqual(pageBack, answerBack)
        let back = try XCTUnwrap(answerBack)
        print("B93 agreement: steps at \(pageSteps.map { $0.timeIntervalSince(start) / 60 }) min, the page and the answer end the fall at \(back.timeIntervalSince(start) / 60) min")
        XCTAssertGreaterThan(back, at(170), "the step is no return")
    }
}
