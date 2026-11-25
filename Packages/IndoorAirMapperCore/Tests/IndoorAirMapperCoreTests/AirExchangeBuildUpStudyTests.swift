import XCTest
@testable import IndoorAirMapperCore

/// Task b92, item 1: the proof the build-up answer must pass before it is on. A synthetic set from the one-room mass
/// balance, never the owner's rooms or readings: rooms of 20 to 60 cubic metres, 0.2 to 3 air changes an hour, one to
/// four people breathing 0.0032 to 0.0053 L/s each (NIST TN 2213's adults at rest to light activity), Aranet4-like
/// noise and rounding (some of it carrying from minute to minute), a few breath plumes on the sensor, incoming air at
/// 420 to 900 ppm drifting by up to 100 ppm an hour either way, and occupied stretches of 30 minutes to 4 hours after a
/// settled empty start of 30 to 60 minutes. Half the readings mark the arrival, half don't; half run on after people
/// leave, half stop as they leave. The gate (the brief): wherever it gives an answer, the median error within 25
/// percent and 90 percent of answers within 50 percent, in every bin of the true rate, every bin of the stay, and
/// overall. Fix round 1 added flat starts that are an earlier fall's tail and drifts that stop or turn at the arrival.
/// The table prints for the report; with `AirExchangeBuildUp.isOn` on, every seed set must pass the gate.
final class AirExchangeBuildUpStudyTests: XCTestCase {
    private static let origin = Date(timeIntervalSince1970: 1_810_000_000)
    private static let sensor = "Aranet4 STUDY"

    struct Case {
        var volume: Double
        var rate: Double
        var people: Int
        var perPerson: Double
        var background: Double
        var driftPerHour: Double
        var flatMinutes: Int
        var stayMinutes: Int
        var afterMinutes: Int
        var marked: Bool
        var plumes: [(at: Int, rise: Double)]
        var correlation: Double
        /// Fix round 1 (the review's I3): what the flat start is.
        var arm: Arm = .steadyDrift
        /// For `fallTail`: how far above its level the room still was at the reading's start, in ppm.
        var tailPPM: Double = 0
    }

    enum Arm: String, CaseIterable {
        /// The incoming air drifts in a straight line for the whole reading (the first study's only arm).
        case steadyDrift
        /// No drift: the flat start is the tail of an earlier fall, still sinking at the room's own rate.
        case fallTail
        /// The incoming air drifts until the arrival, then holds.
        case driftStops
        /// The incoming air drifts until the arrival, then turns back at the same speed.
        case driftTurns
    }

    static func makeCase(seed: UInt64) -> Case {
        var random = Caimira.SeededGenerator(seed: seed &* 7_919 &+ 17)
        let volume = random.uniform(low: 20, high: 60)
        let rate = exp(random.uniform(low: log(0.2), high: log(3)))
        let people = 1 + Int(random.uniform() * 4)
        let perPerson = random.uniform(low: 0.0032, high: 0.0053)
        let background = random.uniform(low: 420, high: 900)
        let drift = random.uniform(low: -100, high: 100)
        let flat = Int(random.uniform(low: 30, high: 60))
        let stay = Int(random.uniform(low: 30, high: 240))
        let after = random.uniform() < 0.5 ? 0 : Int(random.uniform(low: 30, high: 90))
        let marked = random.uniform() < 0.5
        let plumeCount = Int(random.uniform() * 3)
        let plumes: [(at: Int, rise: Double)] = (0..<plumeCount).map { _ in
            (flat + Int(random.uniform() * Double(stay)), random.uniform(low: 60, high: 150))
        }
        let correlation = random.uniform() < 0.5 ? 0 : 0.5
        // Fix round 1: 40 percent a steady drift, 20 percent each of the other three.
        let pick = random.uniform()
        let arm: Arm = pick < 0.4 ? .steadyDrift : pick < 0.6 ? .fallTail : pick < 0.8 ? .driftStops : .driftTurns
        let tail = random.uniform(low: 30, high: 300)
        return Case(volume: volume, rate: rate, people: people, perPerson: perPerson, background: background, driftPerHour: arm == .fallTail ? 0 : drift,
                    flatMinutes: flat, stayMinutes: stay, afterMinutes: after, marked: marked, plumes: plumes, correlation: correlation,
                    arm: arm, tailPPM: arm == .fallTail ? tail : 0)
    }

    /// The room's CO2 minute by minute: dC/dt = rate (B(t) - C) + N(t) g, in 6-second steps, from the level an empty
    /// room holds while its incoming air drifts (B - drift / rate). Breath plumes ride on the sensor only: a rise over
    /// 6 minutes, back over 20.
    static func clean(_ made: Case) -> [Double] {
        let run = made.flatMinutes + made.stayMinutes + made.afterMinutes
        let perPersonPPMPerHour = made.perPerson * 3.6e6 / made.volume
        var level = made.background - made.driftPerHour / made.rate + made.tailPPM
        var curve: [Double] = []
        let steps = 10
        let arrivalHours = Double(made.flatMinutes) / 60
        for minute in 0..<run {
            curve.append(level)
            let inRoom = minute >= made.flatMinutes && minute < made.flatMinutes + made.stayMinutes ? made.people : 0
            for step in 0..<steps {
                let hours = (Double(minute) + Double(step) / Double(steps)) / 60
                let drifted: Double
                switch made.arm {
                case .steadyDrift, .fallTail: drifted = made.driftPerHour * hours
                case .driftStops: drifted = made.driftPerHour * min(hours, arrivalHours)
                case .driftTurns: drifted = made.driftPerHour * (hours < arrivalHours ? hours : 2 * arrivalHours - hours)
                }
                let incoming = made.background + drifted
                let change = made.rate * (incoming - level) + Double(inRoom) * perPersonPPMPerHour
                level += change / 60 / Double(steps)
            }
        }
        for plume in made.plumes {
            for minute in plume.at..<min(plume.at + 26, run) {
                let since = Double(minute - plume.at)
                curve[minute] += since < 6 ? plume.rise * since / 6 : plume.rise * max(0, 1 - (since - 6) / 20)
            }
        }
        return curve
    }

    private static func reading(_ made: Case, seed: UInt64) -> (session: CO2Session, minutes: [CO2SessionMinute], air: CO2SessionAir) {
        let curve = Self.clean(made)
        var synthetic = AirExchangeSyntheticReadings(seed: seed, correlation: made.correlation)
        let readings = curve.indices.map { minute in
            CO2Reading(time: origin.addingTimeInterval(Double(minute) * 60), co2PPM: Int(synthetic.noisy(curve[minute])),
                       temperatureCelsius: 21 + Double(minute % 3) * 0.1, humidityPercent: 40, pressureHPa: 1010, sensorID: sensor, source: .history)
        }
        let stop = origin.addingTimeInterval(Double(curve.count) * 60)
        var session = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: origin, placement: .notPlaced(heightMeters: nil),
                                 notes: "", sensorIntervalSeconds: 60)
        session.stoppedAt = stop
        let arrival = origin.addingTimeInterval(Double(made.flatMinutes) * 60)
        let leaving = origin.addingTimeInterval(Double(made.flatMinutes + made.stayMinutes) * 60)
        var rows: [CO2SessionAir.PeopleChange]
        if made.marked {
            rows = [.init(at: origin, people: 0), .init(at: arrival, people: made.people)]
            if made.afterMinutes > 0 { rows.append(.init(at: leaving, people: 0)) }
        } else {
            rows = [.init(at: origin, people: made.people)]
        }
        return (session, CO2SessionRules.minutes(start: origin, stop: stop, sensorID: sensor, readings: readings), CO2SessionAir(peopleChanges: rows, airCleanerRunning: false))
    }

    struct Tally {
        var cases = 0
        var errors: [Double] = []
        var fallAnswers = 0
        var medianSize: Double {
            let sizes = errors.map(abs).sorted()
            guard !sizes.isEmpty else { return .nan }
            return sizes.count % 2 == 1 ? sizes[sizes.count / 2] : (sizes[sizes.count / 2 - 1] + sizes[sizes.count / 2]) / 2
        }
        var medianSigned: Double {
            let sorted = errors.sorted()
            guard !sorted.isEmpty else { return .nan }
            return sorted[sorted.count / 2]
        }
        func share(within limit: Double) -> Double {
            errors.isEmpty ? .nan : Double(errors.filter { abs($0) <= limit }.count) / Double(errors.count)
        }
        var passes: Bool { errors.isEmpty || (medianSize <= AirExchangeBuildUp.gateMedianError && share(within: 0.5) >= AirExchangeBuildUp.gateShareWithinHalf) }
    }

    /// Fix round 1 (the review's I1): 1,200 readings, so the short stays have answers enough to judge.
    static let caseCount = 1_200
    /// The seed sets of the gate. Fix round 1: 200,001 to 201,200 and 300,001 to 301,200, two sets no rule was shaped
    /// on, each run once after the rules were committed (2f5109cf, fbf465df); the rule is on only if both pass in every
    /// bin. The rules were worked out on seeds 1 to 1,200, 10,001 to 10,600 and the reviewer's 50,001 and 90,001
    /// sets. `B92_STUDY_OFFSET` runs one other set instead (it then judges the switch on that set alone).
    static var seedOffsets: [UInt64] {
        ProcessInfo.processInfo.environment["B92_STUDY_OFFSET"].flatMap(UInt64.init).map { [$0] } ?? [200_000, 300_000]
    }

    /// Fix round 1's verdict: 200,000 passed every bin; 300,000 failed the slowest bin (7 of 8 answers within 50
    /// percent, one miss where the incoming air's drift turned at the arrival), so the switch is off.
    ///
    /// Task b93's ruling: the test goes one way only. With the switch on, every seed set must pass; off with a passing
    /// gate is allowed. Since b93's step rule both sets pass, but they already judged the rise answer once and failed,
    /// and the rule has changed since, so they couldn't give a fresh verdict.
    ///
    /// Task b97: the switch is on. The fresh run after b93's review (build-2 7c1204a1, `B92_STUDY_OFFSET` 500,000 and
    /// 600,000, run once, no rule changed after) passed every bin of both: 138 and 136 answers, median error 7 and 9
    /// percent, 100 and 99 percent within 50 percent. The default seeds here stay 200,000 and 300,000, which pass too.
    /// A future change to the rise's rules needs a fresh verdict on sets never used: 1,100,000 and 1,200,000 (used so
    /// far: 0, 10,000, 50,000, 90,000, 200,000, 300,000, 500,000 and 600,000).
    ///
    /// One test per seed set (2026-11-17), so a run with `--parallel` judges the two sets side by side. With the
    /// switch on, every set must pass. `B92_STUDY_OFFSET` runs its one set in the first test and skips the second.
    func testTheBuildUpAnswerPassesTheGateBeforeItIsOnFirstSeedSet() {
        judge(setNumber: 0)
    }

    func testTheBuildUpAnswerPassesTheGateBeforeItIsOnSecondSeedSet() throws {
        try XCTSkipUnless(Self.seedOffsets.count > 1, "B92_STUDY_OFFSET runs one seed set, in the first test")
        judge(setNumber: 1)
    }

    private func judge(setNumber: Int) {
        let offset = Self.seedOffsets[setNumber]
        let passes = gate(offset: offset)
        // Audit TEST-10: asserted every run, not only inside `if isOn`. The answer is on (task b97); turning it off
        // changes what this study proves, so that change has to come here too.
        XCTAssertTrue(AirExchangeBuildUp.isOn, "the build-up answer is on; if it goes off, say here what this study checks then")
        XCTAssertTrue(passes, "on only when every seed set passes the gate (seeds from \(offset + 1))")
    }

    /// Every reading of a seed set worked out side by side on all the Mac's cores (2026-11-17); the tally goes through
    /// the answers in seed order, so the verdict and the printed table are the same as one reading at a time.
    private static func answers(for seeds: [UInt64]) -> [(made: Case, both: (result: AirExchangeResult, rise: AirExchangeResult?))] {
        sideBySide(seeds.count) { index in
            let seed = seeds[index]
            let made = makeCase(seed: seed)
            let built = reading(made, seed: seed)
            let both = CO2AirExchange.resultAndRise(session: built.session, minutes: built.minutes, air: built.air, volumeCubicMeters: made.volume,
                                                    placement: nil, buildUp: true, crossCheck: false)
            return (made, both)
        }
    }

    private func gate(offset: UInt64) -> Bool {
        let bins: [(name: String, range: Range<Double>)] = [("0.2 to 0.5", 0.2..<0.5), ("0.5 to 1", 0.5..<1), ("1 to 2", 1..<2), ("2 to 3", 2..<3.01)]
        var byRate = [Tally](repeating: Tally(), count: bins.count)
        var byLength: [String: Tally] = [:]
        var byMarked: [Bool: Tally] = [:]
        var byArm: [Arm: Tally] = [:]
        var overall = Tally()
        var refused: [String: Int] = [:]
        let seeds = Array((offset + 1)...(offset + UInt64(Self.caseCount)))
        for (seed, answer) in zip(seeds, Self.answers(for: seeds)) {
            let made = answer.made
            let both = answer.both
            let result = both.result
            let bin = bins.firstIndex { $0.range.contains(made.rate) } ?? bins.count - 1
            let length = made.stayMinutes < 60 ? "30 to 60 min" : made.stayMinutes < 120 ? "1 to 2 h" : "2 to 4 h"
            byRate[bin].cases += 1
            byLength[length, default: Tally()].cases += 1
            byMarked[made.marked, default: Tally()].cases += 1
            byArm[made.arm, default: Tally()].cases += 1
            overall.cases += 1
            if result.method != .riseAfterPeopleCame, result.hasRate {
                byRate[bin].fallAnswers += 1
                overall.fallAnswers += 1
                continue
            }
            guard result.hasRate, let found = result.ratePerHour else {
                // Fix round 1 (M2): why the rise gave none, from the very call that made the answer.
                refused[both.rise?.reasons.first?.rawValue ?? "notRead", default: 0] += 1
                continue
            }
            XCTAssertEqual(result.quality, .rough, "a rise is always rough")
            XCTAssertTrue(result.reasons.contains(.fromARise))
            let error = found / made.rate - 1
            byRate[bin].errors.append(error)
            byLength[length]?.errors.append(error)
            byMarked[made.marked]?.errors.append(error)
            byArm[made.arm]?.errors.append(error)
            overall.errors.append(error)
            if abs(error) > 0.5 {
                print(String(format: "BUILDUP MISS | seed %llu | true %.2f | found %.2f | V %.0f | N %d | drift %+.0f | stay %d | marked %@ | plumes %d | carry %.1f | %@",
                             seed, made.rate, found, made.volume, made.people, made.driftPerHour, made.stayMinutes, made.marked ? "yes" : "no", made.plumes.count,
                             made.correlation, made.arm.rawValue))
            }
        }
        func row(_ name: String, _ tally: Tally) -> String {
            String(format: "BUILDUP | %@ | %d | %d | %.0f%% | %+.0f%% | %.0f%% | %.0f%% | %@ |", name, tally.cases, tally.errors.count, tally.medianSize * 100,
                   tally.medianSigned * 100, tally.share(within: 0.25) * 100, tally.share(within: 0.5) * 100, tally.passes ? "yes" : "no")
        }
        print("BUILDUP | seeds from \(offset + 1) |")
        print("BUILDUP | true rate an hour | readings | answers | median size of error | median error | within 25 percent | within 50 percent | passes |")
        for (index, bin) in bins.enumerated() { print(row(bin.name, byRate[index])) }
        for name in ["30 to 60 min", "1 to 2 h", "2 to 4 h"] { print(row("stay " + name, byLength[name] ?? Tally())) }
        print(row("marked", byMarked[true] ?? Tally()))
        print(row("unmarked", byMarked[false] ?? Tally()))
        for arm in Arm.allCases { print(row("arm " + arm.rawValue, byArm[arm] ?? Tally())) }
        print(row("all", overall))
        print("BUILDUP fall answers instead: \(overall.fallAnswers)")
        let refusedCount = refused.values.reduce(0, +)
        print("BUILDUP refused (\(refusedCount)): " + refused.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        XCTAssertEqual(refusedCount + overall.errors.count + overall.fallAnswers, overall.cases, "the tally sums")
        // Fix round 1 (I1): every bin the brief names: the true rate and the stay, and all together.
        let passes = overall.passes && byRate.allSatisfy(\.passes) && byLength.values.allSatisfy(\.passes)
        XCTAssertGreaterThan(overall.errors.count, Self.caseCount / 20, "it answers often enough to judge (fix round 1: the stricter rules answer about 1 reading in 12)")
        print("BUILDUP | seeds from \(offset + 1) | passes: \(passes ? "yes" : "no") |")
        return passes
    }
}
