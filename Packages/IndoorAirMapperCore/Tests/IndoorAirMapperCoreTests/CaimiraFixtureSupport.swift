import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// A fixture written by Scripts/caimira-oracle/make_fixtures.py: the inputs of one case, and what the real
/// CAiMIRA package computes for them (its deterministic presets, a Monte Carlo reference run, and a few
/// recorded samples with their exact numbers).
struct CaimiraFixture: Decodable {
    let caimiraVersion: String
    let name: String
    let description: String
    let inputs: Inputs
    let deterministic: Outputs
    let monteCarlo: MonteCarloOutputs
    let recordedSamples: RecordedSamples

    struct Piecewise: Decodable {
        let transitionTimes: [Double]
        let values: [Double]
    }

    struct IntPiecewise: Decodable {
        let transitionTimes: [Double]
        let values: [Int]
    }

    struct IntervalDescription: Decodable {
        struct Periodic: Decodable {
            let period: Double
            let duration: Double
            let start: Double
        }
        let periodic: Periodic?
        let specific: [[Double]]?
    }

    struct RoomDescription: Decodable {
        let volume: Double
        let humidity: Double
        let insideTemp: Piecewise
    }

    struct VentilationDescription: Decodable {
        let kind: String
        let active: IntervalDescription?
        let airExchange: Double?
        let flow: Double?
        let outsideTemp: Piecewise?
        let windowHeight: Double?
        let openingLength: Double?
        let windowWidth: Double?
        let numberOfWindows: Int?
        let value: Piecewise?
    }

    enum Number: Decodable {
        case constant(Int)
        case varying(IntPiecewise)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let count = try? container.decode(Int.self) {
                self = .constant(count)
            } else {
                self = .varying(try container.decode(IntPiecewise.self))
            }
        }
    }

    enum ExpirationDescription: Decodable {
        case named(String)
        case blend([String: Double])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let name = try? container.decode(String.self) {
                self = .named(name)
            } else {
                self = .blend(try container.decode([String: Double].self))
            }
        }
    }

    struct InfectedDescription: Decodable {
        let number: Number
        let presence: IntervalDescription?
        let activity: String
        let expiration: ExpirationDescription
        let deterministicExpiration: String?
        let mask: String
        let virus: String
        let hostImmunity: Double
    }

    struct ExposedDescription: Decodable {
        let number: Int
        let presence: IntervalDescription
        let activity: String
        let mask: String
        let hostImmunity: Double
    }

    struct CasesDescription: Decodable {
        let geographicPopulation: Int
        let geographicCases: Int
        let ascertainmentBias: Int
    }

    struct Inputs: Decodable {
        let room: RoomDescription
        let ventilation: [VentilationDescription]
        let infected: InfectedDescription
        let exposed: ExposedDescription
        let evaporationFactor: Double
        let cases: CasesDescription?
        let times: [Double]
    }

    /// What CAiMIRA computed: series at `inputs.times` and the totals. Null where CAiMIRA cannot answer.
    struct Outputs: Decodable {
        let stateChangeTimes: [Double]
        let airExchange: [Double]
        let removalRate: [Double]
        let concentration: [Double]
        let cumulativeDose: [Double]
        let probability: [Double]
        let emissionRatePerPerson: Double
        let depositedExposure: Double
        let infectionProbability: Double
        let expectedNewCases: Double
        let reproductionNumber: Double?
        let totalProbabilityRule: Double?
    }

    struct MonteCarloOutputs: Decodable {
        let referenceSampleSize: Int
        let seed: Int
        let testSampleSize: Int
        let relativeSpreadAtTestSampleSize: [String: Double]
        let relativeTolerance: [String: Double]
        let outputs: Outputs

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            referenceSampleSize = try container.decode(Int.self, forKey: .referenceSampleSize)
            seed = try container.decode(Int.self, forKey: .seed)
            testSampleSize = try container.decode(Int.self, forKey: .testSampleSize)
            relativeSpreadAtTestSampleSize = try container.decode([String: Double].self, forKey: .relativeSpreadAtTestSampleSize)
            relativeTolerance = try container.decode([String: Double].self, forKey: .relativeTolerance)
            outputs = try Outputs(from: decoder)
        }

        private enum Keys: String, CodingKey {
            case referenceSampleSize, seed, testSampleSize, relativeSpreadAtTestSampleSize, relativeTolerance
        }
    }

    /// A sampled parameter: one number per sample, or the one number when it was not sampled, or nothing.
    enum SampledValue: Decodable {
        case none
        case single(Double)
        case many([Double])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .none
            } else if let value = try? container.decode(Double.self) {
                self = .single(value)
            } else {
                self = .many(try container.decode([Double].self))
            }
        }

        var vectorised: Caimira.VectorisedFloat? {
            switch self {
            case .none: return nil
            case .single(let value): return Caimira.VectorisedFloat(value)
            case .many(let values): return Caimira.VectorisedFloat(values)
            }
        }
    }

    struct InfectedSamples: Decodable {
        let viralLoadInSputum: SampledValue
        let infectiousDose: SampledValue
        let viableToRNARatio: SampledValue
        let inhalationRate: SampledValue
        let exhalationRate: SampledValue
        let maskInhale: SampledValue
        let maskExhale: SampledValue
        let diameter: SampledValue
        let cn: Double
    }

    struct ExposedSamples: Decodable {
        let inhalationRate: SampledValue
        let exhalationRate: SampledValue
        let maskInhale: SampledValue
        let maskExhale: SampledValue
    }

    struct Samples: Decodable {
        let infected: InfectedSamples
        let exposed: ExposedSamples
    }

    struct RecordedSamples: Decodable {
        let sampleSize: Int
        let samples: Samples
        let outputs: Outputs
        let infectionProbabilityPerSample: [Double]
        let depositedExposurePerSample: [Double]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            sampleSize = try container.decode(Int.self, forKey: .sampleSize)
            samples = try container.decode(Samples.self, forKey: .samples)
            infectionProbabilityPerSample = try container.decode([Double].self, forKey: .infectionProbabilityPerSample)
            depositedExposurePerSample = try container.decode([Double].self, forKey: .depositedExposurePerSample)
            outputs = try Outputs(from: decoder)
        }

        private enum Keys: String, CodingKey {
            case sampleSize, samples, infectionProbabilityPerSample, depositedExposurePerSample
        }
    }

    /// Every fixture in Fixtures/caimira, by name.
    static func loadAll(file: StaticString = #filePath, line: UInt = #line) throws -> [CaimiraFixture] {
        let folder = try XCTUnwrap(Bundle.module.url(forResource: "caimira", withExtension: nil, subdirectory: "Fixtures"), file: file, line: line)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThanOrEqual(files.count, 8, "the brief asks for the two forms and at least six rooms", file: file, line: line)
        return try files.map { try JSONDecoder().decode(CaimiraFixture.self, from: Data(contentsOf: $0)) }
    }
}

/// Builds the Swift models from a fixture's inputs, the way the oracle builds CAiMIRA's.
enum CaimiraFixtureBuilder {
    static func interval(_ description: CaimiraFixture.IntervalDescription) -> any Caimira.Interval {
        if let periodic = description.periodic {
            return Caimira.PeriodicInterval(period: periodic.period, duration: periodic.duration, start: periodic.start)
        }
        return Caimira.SpecificInterval((description.specific ?? []).map { ($0[0], $0[1]) })
    }

    static func piecewise(_ description: CaimiraFixture.Piecewise) throws -> Caimira.PiecewiseConstant {
        try Caimira.PiecewiseConstant(transitionTimes: description.transitionTimes, values: description.values)
    }

    static func room(_ description: CaimiraFixture.RoomDescription) throws -> Caimira.Room {
        Caimira.Room(volume: Caimira.VectorisedFloat(description.volume), insideTemp: try piecewise(description.insideTemp),
                     humidity: Caimira.VectorisedFloat(description.humidity))
    }

    static func ventilation(_ descriptions: [CaimiraFixture.VentilationDescription]) throws -> any Caimira.VentilationModel {
        let parts = try descriptions.map(ventilationComponent)
        return parts.count == 1 ? parts[0] : Caimira.MultipleVentilation(parts)
    }

    static func ventilationComponent(_ d: CaimiraFixture.VentilationDescription) throws -> any Caimira.VentilationModel {
        switch d.kind {
        case "airChange":
            return Caimira.AirChange(active: interval(d.active!), airExchangeRate: Caimira.VectorisedFloat(d.airExchange!))
        case "hvacMechanical":
            return Caimira.HVACMechanical(active: interval(d.active!), flow: Caimira.VectorisedFloat(d.flow!))
        case "hepaFilter":
            return Caimira.HEPAFilter(active: interval(d.active!), flow: Caimira.VectorisedFloat(d.flow!))
        case "slidingWindow":
            return Caimira.SlidingWindow(active: interval(d.active!), outsideTemp: try piecewise(d.outsideTemp!),
                                         windowHeight: Caimira.VectorisedFloat(d.windowHeight!), openingLength: Caimira.VectorisedFloat(d.openingLength!),
                                         numberOfWindows: d.numberOfWindows ?? 1)
        case "hingedWindow":
            return Caimira.HingedWindow(active: interval(d.active!), outsideTemp: try piecewise(d.outsideTemp!),
                                        windowHeight: Caimira.VectorisedFloat(d.windowHeight!), openingLength: Caimira.VectorisedFloat(d.openingLength!),
                                        windowWidth: Caimira.VectorisedFloat(d.windowWidth!), numberOfWindows: d.numberOfWindows ?? 1)
        case "custom":
            return Caimira.CustomVentilation(ventilationValue: try piecewise(d.value!))
        default:
            throw NSError(domain: "CaimiraFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "unknown ventilation kind \(d.kind)"])
        }
    }

    static func occupancy(_ description: CaimiraFixture.InfectedDescription) throws -> (Caimira.Occupancy, (any Caimira.Interval)?) {
        switch description.number {
        case .constant(let count):
            return (.constant(count), interval(description.presence!))
        case .varying(let piecewise):
            return (.varying(try Caimira.IntPiecewiseConstant(transitionTimes: piecewise.transitionTimes, values: piecewise.values)), nil)
        }
    }

    static func cases(_ description: CaimiraFixture.CasesDescription?) -> Caimira.Cases {
        guard let description else { return Caimira.Cases() }
        return Caimira.Cases(geographicPopulation: description.geographicPopulation, geographicCases: description.geographicCases,
                             ascertainmentBias: description.ascertainmentBias)
    }

    /// The deterministic twin: CAiMIRA's fixed presets (`Virus.types` and friends).
    static func deterministicModel(_ fixture: CaimiraFixture) throws -> Caimira.ExposureModel {
        let inputs = fixture.inputs
        let (number, presence) = try occupancy(inputs.infected)
        let expirationName: String
        switch inputs.infected.expiration {
        case .named(let name): expirationName = name
        case .blend: expirationName = try XCTUnwrap(inputs.infected.deterministicExpiration, "a blended case names its twin's expiration")
        }
        let infected = try Caimira.InfectedPopulation(
            number: number, presence: presence,
            activity: try XCTUnwrap(Caimira.Activity.types[inputs.infected.activity]),
            mask: try XCTUnwrap(Caimira.Mask.types[inputs.infected.mask]),
            hostImmunity: inputs.infected.hostImmunity,
            virus: try XCTUnwrap(Caimira.Virus.types[inputs.infected.virus]),
            expiration: try XCTUnwrap(Caimira.Expiration.types[expirationName]))
        let concentration = Caimira.ConcentrationModel(room: try room(inputs.room), ventilation: try ventilation(inputs.ventilation),
                                                       infected: infected, evaporationFactor: inputs.evaporationFactor)
        let exposed = try Caimira.Population(
            number: .constant(inputs.exposed.number), presence: interval(inputs.exposed.presence),
            activity: try XCTUnwrap(Caimira.Activity.types[inputs.exposed.activity]),
            mask: try XCTUnwrap(Caimira.Mask.types[inputs.exposed.mask]), hostImmunity: inputs.exposed.hostImmunity)
        return try Caimira.ExposureModel(concentrationModel: concentration, exposed: exposed, geographicalData: cases(inputs.cases))
    }

    /// The vectorised model built from the recorded samples, exactly as CAiMIRA's `build_model` left it.
    static func recordedSamplesModel(_ fixture: CaimiraFixture) throws -> Caimira.ExposureModel {
        let inputs = fixture.inputs
        let samples = fixture.recordedSamples.samples
        let (number, presence) = try occupancy(inputs.infected)
        let infected = try Caimira.InfectedPopulation(
            number: number, presence: presence,
            activity: Caimira.Activity(inhalationRate: try XCTUnwrap(samples.infected.inhalationRate.vectorised),
                                       exhalationRate: try XCTUnwrap(samples.infected.exhalationRate.vectorised)),
            mask: Caimira.Mask(etaInhale: try XCTUnwrap(samples.infected.maskInhale.vectorised), etaExhale: samples.infected.maskExhale.vectorised),
            hostImmunity: inputs.infected.hostImmunity,
            virus: Caimira.Virus(viralLoadInSputum: try XCTUnwrap(samples.infected.viralLoadInSputum.vectorised),
                                 infectiousDose: try XCTUnwrap(samples.infected.infectiousDose.vectorised),
                                 viableToRNARatio: try XCTUnwrap(samples.infected.viableToRNARatio.vectorised),
                                 transmissibilityFactor: try XCTUnwrap(Caimira.Virus.types[inputs.infected.virus]).transmissibilityFactor),
            expiration: Caimira.Expiration(diameter: try XCTUnwrap(samples.infected.diameter.vectorised), cn: samples.infected.cn))
        let concentration = Caimira.ConcentrationModel(room: try room(inputs.room), ventilation: try ventilation(inputs.ventilation),
                                                       infected: infected, evaporationFactor: inputs.evaporationFactor)
        let exposed = try Caimira.Population(
            number: .constant(inputs.exposed.number), presence: interval(inputs.exposed.presence),
            activity: Caimira.Activity(inhalationRate: try XCTUnwrap(samples.exposed.inhalationRate.vectorised),
                                       exhalationRate: try XCTUnwrap(samples.exposed.exhalationRate.vectorised)),
            mask: Caimira.Mask(etaInhale: try XCTUnwrap(samples.exposed.maskInhale.vectorised), etaExhale: samples.exposed.maskExhale.vectorised),
            hostImmunity: inputs.exposed.hostImmunity)
        return try Caimira.ExposureModel(concentrationModel: concentration, exposed: exposed, geographicalData: cases(inputs.cases))
    }

    /// The Monte Carlo model with CAiMIRA's distributions, as the calculator's form builds it.
    static func monteCarloModel(_ fixture: CaimiraFixture) throws -> Caimira.MonteCarlo.ExposureModel {
        let inputs = fixture.inputs
        let (number, presence) = try occupancy(inputs.infected)
        let expiration: Caimira.MonteCarlo.Expiration
        switch inputs.infected.expiration {
        case .named(let name): expiration = try XCTUnwrap(Caimira.MonteCarlo.expirationDistribution(named: name))
        case .blend(let weights): expiration = try XCTUnwrap(Caimira.MonteCarlo.blendedExpiration(weights: weights))
        }
        let infected = Caimira.MonteCarlo.InfectedPopulation(
            number: number, presence: presence,
            activity: try XCTUnwrap(Caimira.MonteCarlo.activityDistributions[inputs.infected.activity]),
            mask: try XCTUnwrap(Caimira.MonteCarlo.mask(named: inputs.infected.mask)),
            hostImmunity: inputs.infected.hostImmunity,
            virus: try XCTUnwrap(Caimira.MonteCarlo.virusDistributions[inputs.infected.virus]),
            expiration: expiration)
        let concentration = Caimira.MonteCarlo.ConcentrationModel(room: Caimira.MonteCarlo.Room(try room(inputs.room)),
                                                                  ventilation: try ventilation(inputs.ventilation),
                                                                  infected: infected, evaporationFactor: inputs.evaporationFactor)
        let exposed = Caimira.MonteCarlo.Population(
            number: .constant(inputs.exposed.number), presence: interval(inputs.exposed.presence),
            activity: try XCTUnwrap(Caimira.MonteCarlo.activityDistributions[inputs.exposed.activity]),
            mask: try XCTUnwrap(Caimira.MonteCarlo.mask(named: inputs.exposed.mask)), hostImmunity: inputs.exposed.hostImmunity)
        return Caimira.MonteCarlo.ExposureModel(concentrationModel: concentration, exposed: exposed, geographicalData: cases(inputs.cases))
    }

    /// The outputs of a built model in the fixture's layout; a `reduce` of the mean for vectorised models.
    static func evaluate(_ model: Caimira.ExposureModel, times: [Double]) throws -> CaimiraFixture.Outputs {
        let concentration = model.concentrationModels[0]
        let doses = times.map { model.longRangeDepositedExposureBetweenBounds(time1: 0, time2: $0) }
        return CaimiraFixture.Outputs(
            stateChangeTimes: concentration.stateChangeTimes,
            airExchange: times.map { concentration.ventilation.airExchange(room: concentration.room, time: $0).mean },
            removalRate: times.map { concentration.removalRate(time: $0).mean },
            concentration: times.map { model.longRangeConcentration(time: $0) },
            cumulativeDose: doses.map(\.mean),
            probability: doses.map { model.infectionProbability(dose: $0).mean },
            emissionRatePerPerson: concentration.infected.emissionRatePerPersonWhenPresent().mean,
            depositedExposure: model.depositedExposure().mean,
            infectionProbability: model.individualInfectionProbability().mean,
            expectedNewCases: model.expectedNewCases().mean,
            reproductionNumber: try? model.reproductionNumber().mean,
            totalProbabilityRule: try? model.totalProbabilityRule())
    }
}

/// `np.testing.assert_allclose`: relative to the expected, with an absolute floor for values near zero.
func assertClose(_ actual: Double, _ expected: Double, relative: Double, absolute: Double = 1e-12, _ message: String,
                 file: StaticString = #filePath, line: UInt = #line) {
    if expected.isNaN {
        XCTAssertTrue(actual.isNaN, "\(message): expected not a number, got \(actual)", file: file, line: line)
        return
    }
    let allowed = absolute + relative * abs(expected)
    XCTAssertLessThanOrEqual(abs(actual - expected), allowed,
                             "\(message): got \(actual), CAiMIRA says \(expected) (allowed \(allowed))", file: file, line: line)
}

func assertClose(_ actual: [Double], _ expected: [Double], relative: Double, absolute: Double = 1e-12, _ message: String,
                 file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(actual.count, expected.count, "\(message): lengths", file: file, line: line)
    for (index, pair) in zip(actual, expected).enumerated() {
        assertClose(pair.0, pair.1, relative: relative, absolute: absolute, "\(message)[\(index)]", file: file, line: line)
    }
}
