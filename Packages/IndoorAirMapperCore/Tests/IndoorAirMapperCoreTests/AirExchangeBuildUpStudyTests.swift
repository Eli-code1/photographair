import XCTest
@testable import IndoorAirMapperCore

/// Task b92, item 1: the proof the build-up answer must pass before it is on. A synthetic set from the one-room mass
/// balance, never the owner's rooms or readings: rooms of 20 to 60 cubic metres, 0.2 to 3 air changes an hour, one to
/// four people breathing 0.0032 to 0.0053 L/s each (NIST TN 2213's adults at rest to light activity), Aranet4-like
/// noise and rounding (some of it carrying from minute to minute), a few breath plumes on the sensor, incoming air at
/// 420 to 900 ppm drifting by up to 100 ppm an hour either way, and occupied stretches of 30 minutes to 4 hours after a
/// settled empty start of 30 to 60 minutes. Half the readings mark the arrival, half don't; half run on after people
/// leave, half stop as they leave. The gate (the brief): wherever it gives an answer, the median error within 25
/// percent and 90 percent of answers within 50 percent, in every bin of the true rate and overall. The table prints
/// for the report; `AirExchangeBuildUp.isOn` must match the gate.
final class AirExchangeBuildUpStudyTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_810_000_000)
    private let sensor = "Aranet4 STUDY"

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
        return Case(volume: volume, rate: rate, people: people, perPerson: perPerson, background: background, driftPerHour: drift,
                    flatMinutes: flat, stayMinutes: stay, afterMinutes: after, marked: marked, plumes: plumes, correlation: correlation)
    }

    /// The room's CO2 minute by minute: dC/dt = rate (B(t) - C) + N(t) g, in 6-second steps, from the level an empty
    /// room holds while its incoming air drifts (B - drift / rate). Breath plumes ride on the sensor only: a rise over
    /// 6 minutes, back over 20.
    static func clean(_ made: Case) -> [Double] {
        let run = made.flatMinutes + made.stayMinutes + made.afterMinutes
        let perPersonPPMPerHour = made.perPerson * 3.6e6 / made.volume
        var level = made.background - made.driftPerHour / made.rate
        var curve: [Double] = []
        let steps = 10
        for minute in 0..<run {
            curve.append(level)
            let inRoom = minute >= made.flatMinutes && minute < made.flatMinutes + made.stayMinutes ? made.people : 0
            for step in 0..<steps {
                let hours = (Double(minute) + Double(step) / Double(steps)) / 60
                let incoming = made.background + made.driftPerHour * hours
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

    private func reading(_ made: Case, seed: UInt64) -> (session: CO2Session, minutes: [CO2SessionMinute], air: CO2SessionAir) {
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

    static let caseCount = 600
    /// The seeds of the gate: 10,001 to 10,600, a set no rule was shaped on. The rules were worked out on seeds 1 to 600
    /// (`B92_STUDY_OFFSET=0` runs those), so the gate reads readings the rules never saw.
    static var seedOffset: UInt64 { ProcessInfo.processInfo.environment["B92_STUDY_OFFSET"].flatMap(UInt64.init) ?? 10_000 }

    func testTheBuildUpAnswerPassesTheGateBeforeItIsOn() {
        let bins: [(name: String, range: Range<Double>)] = [("0.2 to 0.5", 0.2..<0.5), ("0.5 to 1", 0.5..<1), ("1 to 2", 1..<2), ("2 to 3", 2..<3.01)]
        var byRate = [Tally](repeating: Tally(), count: bins.count)
        var byLength: [String: Tally] = [:]
        var byMarked: [Bool: Tally] = [:]
        var overall = Tally()
        var refused: [String: Int] = [:]
        for seed in (Self.seedOffset + 1)...(Self.seedOffset + UInt64(Self.caseCount)) {
            let made = Self.makeCase(seed: seed)
            let built = reading(made, seed: seed)
            let result = CO2AirExchange.result(session: built.session, minutes: built.minutes, air: built.air, volumeCubicMeters: made.volume,
                                               placement: nil, buildUp: true, crossCheck: false)
            let bin = bins.firstIndex { $0.range.contains(made.rate) } ?? bins.count - 1
            let length = made.stayMinutes < 60 ? "30 to 60 min" : made.stayMinutes < 120 ? "1 to 2 h" : "2 to 4 h"
            byRate[bin].cases += 1
            byLength[length, default: Tally()].cases += 1
            byMarked[made.marked, default: Tally()].cases += 1
            overall.cases += 1
            if result.method != .riseAfterPeopleCame, result.hasRate {
                byRate[bin].fallAnswers += 1
                overall.fallAnswers += 1
                continue
            }
            guard result.hasRate, let found = result.ratePerHour else {
                let rise = AirExchangeBuildUp.estimate(readings: CO2AirExchange.readings(built.minutes), arrivals: made.marked ? [origin.addingTimeInterval(Double(made.flatMinutes) * 60)] : [],
                                                       changes: [], room: AirExchangeScreening.Room(volumeCubicMeters: made.volume, people: made.people, monitorNearPeople: false))
                refused[rise.reasons.first?.rawValue ?? "none", default: 0] += 1
                continue
            }
            XCTAssertEqual(result.quality, .rough, "a rise is always rough")
            XCTAssertTrue(result.reasons.contains(.fromARise))
            let error = found / made.rate - 1
            byRate[bin].errors.append(error)
            byLength[length]?.errors.append(error)
            byMarked[made.marked]?.errors.append(error)
            overall.errors.append(error)
            if abs(error) > 0.5 {
                print(String(format: "BUILDUP MISS | seed %llu | true %.2f | found %.2f | V %.0f | N %d | drift %+.0f | stay %d | marked %@ | plumes %d | carry %.1f",
                             seed, made.rate, found, made.volume, made.people, made.driftPerHour, made.stayMinutes, made.marked ? "yes" : "no", made.plumes.count, made.correlation))
            }
        }
        func row(_ name: String, _ tally: Tally) -> String {
            String(format: "BUILDUP | %@ | %d | %d | %.0f%% | %+.0f%% | %.0f%% | %.0f%% | %@ |", name, tally.cases, tally.errors.count, tally.medianSize * 100,
                   tally.medianSigned * 100, tally.share(within: 0.25) * 100, tally.share(within: 0.5) * 100, tally.passes ? "yes" : "no")
        }
        print("BUILDUP | true rate an hour | readings | answers | median size of error | median error | within 25 percent | within 50 percent | passes |")
        for (index, bin) in bins.enumerated() { print(row(bin.name, byRate[index])) }
        for name in ["30 to 60 min", "1 to 2 h", "2 to 4 h"] { print(row("stay " + name, byLength[name] ?? Tally())) }
        print(row("marked", byMarked[true] ?? Tally()))
        print(row("unmarked", byMarked[false] ?? Tally()))
        print(row("all", overall))
        print("BUILDUP fall answers instead: \(overall.fallAnswers)")
        print("BUILDUP refused: " + refused.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        let passes = overall.passes && byRate.allSatisfy(\.passes)
        XCTAssertGreaterThan(overall.errors.count, Self.caseCount / 10, "it answers often enough to judge")
        XCTAssertEqual(AirExchangeBuildUp.isOn, passes, "on only when the study passes the gate")
    }
}
