import XCTest
@testable import IndoorAirMapperCore

/// Fix round 2 of task b92 (the re-review): a calibration step is no return (R1), the upturn judged by the rate on
/// falls whose bottom moves (R2), and the upturn's speed with the same cuts (R5). Every curve is made up from the
/// one-room mass balance with the package's Aranet4-like noise; none is a real room's.
final class CO2ComeBackFixRound2Tests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }

    /// dC/dt = rate (B(t) - C), minute by minute in 6-second steps, B in ppm at hour t.
    private func fall(minutes: Int, rate: Double, from first: Double, incoming: (Double) -> Double) -> [Double] {
        var level = first
        var out: [Double] = []
        for minute in 0..<minutes {
            out.append(level)
            for step in 0..<10 {
                let hours = (Double(minute) + Double(step) / 10) / 60
                level += rate * (incoming(hours) - level) / 600
            }
        }
        return out
    }

    private func readings(_ clean: [Double], seed: UInt64, correlation: Double) -> [AirExchangeReading] {
        var noise = AirExchangeSyntheticReadings(seed: seed, correlation: correlation)
        return clean.indices.map { AirExchangeReading(time: at(Double($0)), ppm: noise.noisy(clean[$0]), temperatureCelsius: 20) }
    }

    private let room = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 2, monitorNearPeople: false)

    private struct Judged {
        var rates84: [Double] = [], rates92: [Double] = []
        var cut84 = 0, cut92 = 0, steps = 0, readings = 0
        static func medianSize(_ errors: [Double]) -> Double {
            let sizes = errors.map(abs).sorted()
            return sizes.isEmpty ? .nan : sizes[sizes.count / 2]
        }
    }

    /// Where build 84's rule and the shipped one end the fall on the same readings, as `comeBack` reads them (the
    /// screening's set-asides out, its calibration steps passed on), and the fall's rate with each end.
    private func judge(_ clean: [Double], rate: Double, seeds: ClosedRange<UInt64> = 1...40) -> Judged {
        var judged = Judged()
        for correlation in [0.0, 0.5] {
            for seed in seeds {
                let all = readings(clean, seed: seed &+ 5_000, correlation: correlation)
                let setAsides = AirExchangeScreening.setAsides(all, room: room)
                let kept = all.compactMap { reading -> (time: Date, ppm: Double)? in
                    guard let ppm = reading.ppm, !setAsides.contains(where: { $0.covers(reading.time) }) else { return nil }
                    return (reading.time, ppm)
                }
                let medians = CO2AirRules.runningMedians(kept.map(\.ppm))
                let steps = CO2FallFinder.stepEnds(setAsides)
                judged.readings += 1
                if !steps.isEmpty { judged.steps += 1 }
                let end84 = AirExchangeTurns.clearRiseAfterAFall(after: at(0), kept: kept, medians: medians).map { kept[$0].time }
                let end92 = CO2FallFinder.comeBack(after: at(0), kept: kept, medians: medians, steps: steps)
                if end84 != nil { judged.cut84 += 1 }
                if end92 != nil { judged.cut92 += 1 }
                let result84 = AirExchangeMethod.estimate(readings: all, emptyFrom: at(0), emptyUntil: end84, room: room, screened: setAsides)
                let result92 = end92 == end84 ? result84
                    : AirExchangeMethod.estimate(readings: all, emptyFrom: at(0), emptyUntil: end92, room: room, screened: setAsides)
                if result84.hasRate, let found = result84.ratePerHour { judged.rates84.append(found / rate - 1) }
                if result92.hasRate, let found = result92.ratePerHour { judged.rates92.append(found / rate - 1) }
            }
        }
        return judged
    }

    /// No worse than build 84's rule by the rate: of the rates given, the median size of error at most 2 points more,
    /// and at least 90 percent as many rates. Cutting alone is no failure.
    private func assertNoWorse(_ name: String, _ judged: Judged, file: StaticString = #filePath, line: UInt = #line) {
        let size84 = Judged.medianSize(judged.rates84), size92 = Judged.medianSize(judged.rates92)
        print(String(format: "B92 FIX2 | %@ | readings %d | steps found %d | cut b84 %d b92 %d | rates b84 %d (size %.1f%%) b92 %d (size %.1f%%) |",
                     name, judged.readings, judged.steps, judged.cut84, judged.cut92, judged.rates84.count, size84 * 100, judged.rates92.count, size92 * 100))
        XCTAssertGreaterThanOrEqual(Double(judged.rates92.count), 0.9 * Double(judged.rates84.count), "\(name): rates", file: file, line: line)
        if !judged.rates84.isEmpty, !judged.rates92.isEmpty {
            XCTAssertLessThanOrEqual(size92, size84 + 0.02, "\(name): size of error", file: file, line: line)
        }
    }

    private func clearFall() -> [Double] { fall(minutes: 360, rate: 0.5, from: 1_150, incoming: { _ in 700 }) }

    // MARK: R1: a calibration step is no return

    func testASeventyPPMStepTheScreeningFindsIsNoReturn() {
        let base = clearFall()
        let stepped = base.indices.map { base[$0] + ($0 >= 120 ? 70 : 0) }
        let judged = judge(stepped, rate: 0.5)
        // The screening finds this step in 36 of the 80 readings (its rule needs both sides flat); where it doesn't, the
        // step reads as an upturn, as any lift of the bottom does, and the rate decides.
        XCTAssertGreaterThan(judged.steps, 0, "the screening finds the step in some readings")
        assertNoWorse("0.5 an hour, +70 ppm step at 120 min", judged)
    }

    func testAFortyPPMStepIsJudgedByTheRate() {
        let base = clearFall()
        for minute in [120, 240] {
            let stepped = base.indices.map { base[$0] + ($0 >= minute ? 40 : 0) }
            assertNoWorse("0.5 an hour, +40 ppm step at \(minute) min", judge(stepped, rate: 0.5))
        }
    }

    // MARK: R2: falls whose bottom moves, judged by the rate

    func testFallsWhoseBottomMovesAreNoWorseByTheRate() {
        assertNoWorse("0.5 an hour, house air climbing 30 ppm an hour", judge(fall(minutes: 360, rate: 0.5, from: 1_150, incoming: { 700 + 30 * $0 }), rate: 0.5))
        assertNoWorse("0.3 an hour, house air climbing 40 ppm an hour", judge(fall(minutes: 420, rate: 0.3, from: 1_300, incoming: { 700 + 40 * $0 }), rate: 0.3))
        let base = clearFall()
        assertNoWorse("0.5 an hour, 20 ppm wander every 2 h", judge(base.indices.map { base[$0] + 20 * sin(2 * .pi * Double($0) / 120) }, rate: 0.5))
    }

    // MARK: R5: the same cuts, faster

    /// The cuts of every shape the come-back tests use, 20 seeds each, independent and carried noise: the carried-along
    /// upturn and fix round 1's give the same reading every time.
    func testTheCarriedAlongUpturnCutsWhereFixRound1Did() {
        var shapes: [[Double]] = []
        for (rate, excess, fallMinutes, rise) in [(1.0, 1_500.0, 120, 110.0), (0.5, 450, 180, 60), (1, 1_000, 180, 60), (2, 1_500, 90, 110), (3, 1_500, 60, 60)] {
            let bottom = 700 + excess * exp(-rate * Double(fallMinutes) / 60)
            let reach = rise / (1 - exp(-rate))
            shapes.append((0..<(fallMinutes + 60)).map { minute in
                minute < fallMinutes ? 700 + excess * exp(-rate * Double(minute) / 60) : bottom + reach * (1 - exp(-rate * Double(minute - fallMinutes) / 60))
            })
        }
        for (rate, excess, minutes) in [(1.0, 1_500.0, 300), (2, 1_000, 300), (3, 1_500, 240), (0.5, 450, 360), (0.3, 600, 420), (1, 600, 360)] {
            shapes.append((0..<minutes).map { 700 + excess * exp(-rate * Double($0) / 60) })
        }
        var compared = 0, cuts = 0
        for shape in shapes {
            for correlation in [0.0, 0.5] {
                for seed in 1...20 as ClosedRange<UInt64> {
                    var noise = AirExchangeSyntheticReadings(seed: seed, correlation: correlation)
                    let kept = shape.indices.map { (time: at(Double($0)), ppm: noise.noisy(shape[$0])) }
                    let medians = CO2AirRules.runningMedians(kept.map(\.ppm))
                    let now = AirExchangeTurns.firstUpturnAfterAFall(after: at(0), kept: kept, medians: medians)
                    let before = UpturnReference.reference(after: at(0), kept: kept, medians: medians)
                    XCTAssertEqual(now, before, "seed \(seed), carry \(correlation)")
                    compared += 1
                    if now != nil { cuts += 1 }
                }
            }
        }
        print("B92 FIX2 the carried-along upturn against fix round 1: \(compared) readings, \(cuts) cuts, all the same")
    }

    /// A 3-day reading at one a minute, the page's worst case: a night's fall, then a flat bottom for the rest (the
    /// upturn reads every minute of it), and the come-back for each fall of a reading with a fall every 12 hours.
    func testAThreeDayReadingIsQuick() {
        let minutes = 3 * 24 * 60
        let flat = (0..<minutes).map { 700 + 800 * exp(-1.0 * Double($0) / 60) }
        var noise = AirExchangeSyntheticReadings(seed: 3)
        let kept = flat.indices.map { (time: at(Double($0)), ppm: noise.noisy(flat[$0])) }
        let medians = CO2AirRules.runningMedians(kept.map(\.ppm))
        let clock = Date()
        let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        _ = CO2FallFinder.comeBack(after: at(0), kept: kept, medians: medians)
        let cpuSeconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu) / 1e9
        let seconds = Date().timeIntervalSince(clock)
        let referenceClock = Date()
        let referenceCPU = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        _ = UpturnReference.reference(after: at(0), kept: kept, medians: medians)
        let referenceCPUSeconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - referenceCPU) / 1e9
        let referenceSeconds = Date().timeIntervalSince(referenceClock)
        // Several falls: 6 hours occupied, then 6 hours empty, six times.
        let cycles = (0..<minutes).map { minute -> Double in
            let inCycle = minute % 720
            return inCycle < 360 ? 1_400 - 700 * exp(-1.0 * Double(inCycle) / 60) : 700 + 700 * exp(-1.0 * Double(inCycle - 360) / 60)
        }
        var cycleNoise = AirExchangeSyntheticReadings(seed: 4)
        let cycled = cycles.indices.map { (time: at(Double($0)), ppm: cycleNoise.noisy(cycles[$0])) }
        let cycledMedians = CO2AirRules.runningMedians(cycled.map(\.ppm))
        let manyClock = Date()
        for leaving in stride(from: 360, to: minutes, by: 720) { _ = CO2FallFinder.comeBack(after: at(Double(leaving)), kept: cycled, medians: cycledMedians) }
        let manySeconds = Date().timeIntervalSince(manyClock)
        print(String(format: "B92 FIX2 3-day reading: %.3f s for one fall and 3 days of bottom (fix round 1's: %.3f s; computing %.3f s against %.3f s); %.3f s for the six falls of a 6-hour cycle",
                     seconds, referenceSeconds, cpuSeconds, referenceCPUSeconds, manySeconds))
        // Audit TEST-12: the two were timed at different moments, so a load between them could fail this with nothing
        // wrong. The times are printed; only a runaway fails.
        XCTAssertLessThan(seconds, 120)
        XCTAssertLessThan(manySeconds, 120)
        // Review 2's note: a loose check against fix round 1's code that load can't fail, on the time this thread spent
        // computing (which a busy Mac doesn't stretch, as SamplerPlacementAdvisorTests reads it): the search is at
        // least no slower than fix round 1's, where it was over 3 times faster. A small floor keeps two tiny times apart.
        XCTAssertLessThan(cpuSeconds, max(referenceCPUSeconds, 0.05), "the come-back search is slower than fix round 1's")
    }
}
