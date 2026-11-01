import Foundation

/// What the person says about a finished reading, and what the CO2 fit and the risk model make of it.
public struct CO2SessionAir: Codable, Equatable, Hashable, Sendable {
    /// From this time on, this many people were in the room. The first is the session's start.
    public struct PeopleChange: Codable, Equatable, Hashable, Sendable {
        public var at: Date
        public var people: Int

        public init(at: Date, people: Int) {
            self.at = at
            self.people = people
        }
    }

    public struct Estimate: Codable, Equatable, Hashable, Sendable {
        public var volumeCubicMeters: Double
        /// One per stretch between the times the air changed.
        public var airChangesPerHour: [Double]
        public var litersPerSecond: [Double]
        /// m3 per hour per person.
        public var exhalationRate: Double
        /// How far the fitted curve sits from the readings, in ppm.
        public var rootMeanSquarePPM: Double
        public var readingsUsed: Int
        public var fitsTheReadings: Bool
        /// The chance, in percent, for one other person, from one infected person.
        public var infectionRiskPercent: Double?
        public var exposedPeople: Int
        public var modelVersion: String
    }

    public var peopleChanges: [PeopleChange]
    /// When a window, door or fan changed during the reading.
    public var airChangedAt: [Date]
    /// An air cleaner ran during the reading. CO2 can't see what it removes, so the fresh air leaves
    /// that out and no infection estimate is made. Nil in a file from before the question.
    public var airCleanerRunning: Bool?
    public var estimate: Estimate?

    public init(peopleChanges: [PeopleChange], airChangedAt: [Date] = [], airCleanerRunning: Bool? = nil, estimate: Estimate? = nil) {
        self.peopleChanges = peopleChanges
        self.airChangedAt = airChangedAt
        self.airCleanerRunning = airCleanerRunning
        self.estimate = estimate
    }
}

public enum CO2AirRules {
    /// A fit needs this long a stretch of kept minutes...
    public static let minimumHours = 0.5
    /// ...and this many readings for every number it finds.
    public static let readingsPerFittedValue = 6
    /// CAiMIRA's own range of breathing, seated at rest to heavy exercise (0.51 to 3.30), with room either side.
    public static let plausibleExhalation = 0.25...4.0
    /// The sensor is good to about 30 ppm plus 3 percent; a fit further off than this has missed something.
    public static let misfitAllowancePPM = 60.0
    public static let misfitShareOfTheRise = 0.25
    /// A smaller swing is within reach of the sensor's error (about 30 ppm plus 3 percent), and a flat line only
    /// gives breathing over air, not the two apart: the fit would stay near its starting guess.
    public static let minimumSwingPPM = 100.0
    /// The swing is read through a running median of this many kept readings: one odd reading isn't the room's air.
    public static let swingMedianReadings = 5
    /// The sensor's stated error, about 30 ppm plus 3 percent of the reading. Two curves closer than it are
    /// curves the sensor doesn't promise to tell apart. Set from the sensor's statement: docs/CAIMIRA.md.
    public static let sensorErrorFixedPPM = 30.0
    public static let sensorErrorShare = 0.03
    public static let riskSamples = 5_000
    public static let riskSeed: UInt64 = 20261031
    /// The port follows this version of CAiMIRA.
    public static let modelVersion = "CAiMIRA 4.19.0"

    public enum Refusal: Error, Equatable {
        case noRoomSize, tooFewReadings, noPeople, tooLittleChange
    }

    /// The CO2 fit over the kept minutes, starting from the first kept reading.
    public static func estimate(session: CO2Session, minutes: [CO2SessionMinute], air: CO2SessionAir,
                                volumeCubicMeters: Double?) throws -> CO2SessionAir.Estimate {
        guard let volumeCubicMeters, volumeCubicMeters > 0 else { throw Refusal.noRoomSize }
        let kept = keptReadings(minutes)
        guard let first = kept.first, let last = kept.last else { throw Refusal.tooFewReadings }
        let origin = first.time
        func hours(_ date: Date) -> Double { date.timeIntervalSince(origin) / 3600 }
        let end = hours(last.time)
        let airTimes = air.airChangedAt.map(hours).filter { $0 > 0 && $0 < end }
        let ventilationTimes = Array(Set([0, end] + airTimes)).sorted()
        guard hasEnoughToFit(hours: end, readings: kept.count, ventilationTimes: ventilationTimes.count) else { throw Refusal.tooFewReadings }

        let changes = air.peopleChanges.sorted { $0.at < $1.at }
        var occupancyTimes = [0.0]
        var people = [changes.last { hours($0.at) <= 0 }?.people ?? changes.first?.people ?? 0]
        for change in changes where hours(change.at) > 0 && hours(change.at) < end {
            occupancyTimes.append(hours(change.at))
            people.append(change.people)
        }
        occupancyTimes.append(end)
        // Someone who left before the first kept minute still counts: the fall of the CO2 after they
        // left gives the fresh air, and no breath is in those minutes to work out.
        let nobodyInTheseMinutes = !people.contains { $0 > 0 }
        guard !nobodyInTheseMinutes || changes.contains(where: { hours($0.at) <= 0 && $0.people > 0 }) else { throw Refusal.noPeople }

        let measured = kept.map(\.ppm)
        let model = try Caimira.CO2DataModel(
            volume: volumeCubicMeters,
            occupancy: Caimira.IntPiecewiseConstant(transitionTimes: occupancyTimes, values: people),
            ventilationTransitionTimes: ventilationTimes,
            times: kept.map { hours($0.time) },
            concentrations: measured,
            startConcentration: first.ppm)
        let rise = swingPPM(measured)
        guard rise >= minimumSwingPPM else { throw Refusal.tooLittleChange }
        let fit = model.fit()
        let rootMeanSquare = fit.misfit / Double(measured.count).squareRoot()
        let fits = (nobodyInTheseMinutes || plausibleExhalation.contains(fit.exhalationRate))
            && rootMeanSquare <= max(misfitAllowancePPM, rise * misfitShareOfTheRise)
        // A fit that doesn't match has no number to doubt, and its own words for the person.
        if fits, !airChangesArePinnedDown(model: model, fit: fit) { throw Refusal.tooLittleChange }
        let exposed = max((people.max() ?? 1) - 1, 1)
        return CO2SessionAir.Estimate(
            volumeCubicMeters: volumeCubicMeters,
            airChangesPerHour: fit.airChanges,
            litersPerSecond: fit.litersPerSecond,
            exhalationRate: fit.exhalationRate,
            rootMeanSquarePPM: rootMeanSquare,
            readingsUsed: measured.count,
            fitsTheReadings: fits,
            // Not a number can't be saved in JSON, and would cost the whole sessions file.
            infectionRiskPercent: (fits && !nobodyInTheseMinutes && air.airCleanerRunning != true ? try? infectionRisk(volume: volumeCubicMeters, ventilationTimes: ventilationTimes,
                                                            airChanges: fit.airChanges, hours: end, exposed: exposed) : nil).flatMap { $0.isFinite ? $0 : nil },
            exposedPeople: exposed,
            modelVersion: modelVersion)
    }

    /// The minutes the fit uses, each with its time and CO2.
    public static func keptReadings(_ minutes: [CO2SessionMinute]) -> [(time: Date, ppm: Double)] {
        minutes.compactMap { minute in
            guard minute.isKept, let reading = minute.reading, let ppm = reading.co2PPM else { return nil }
            return (reading.time, Double(ppm))
        }
    }

    /// Long enough, with enough readings: what the fit asks first, and what the running page looks at.
    public static func hasEnoughToFit(hours: Double, readings: Int, ventilationTimes: Int) -> Bool {
        hours >= minimumHours && readings >= ventilationTimes * readingsPerFittedValue
    }

    /// The sensor's stated error at this average reading.
    public static func sensorErrorPPM(atAverage ppm: Double) -> Double {
        sensorErrorFixedPPM + sensorErrorShare * ppm
    }

    /// How far apart two curves sit, from the two root mean square misfits. Noise adds to a misfit in squares,
    /// so this stays about the same with or without noise, and one odd reading doesn't hide it.
    public static func gapPPM(held: Double, best: Double) -> Double {
        max(held * held - best * best, 0).squareRoot()
    }

    /// Highest less lowest of the running median. A window at either end is shorter.
    public static func swingPPM(_ readings: [Double]) -> Double {
        let reach = swingMedianReadings / 2
        let medians = readings.indices.map { index -> Double in
            let window = readings[max(index - reach, 0)...min(index + reach, readings.count - 1)].sorted()
            let middle = window.count / 2
            return window.count % 2 == 1 ? window[middle] : (window[middle - 1] + window[middle]) / 2
        }
        return (medians.max() ?? 0) - (medians.min() ?? 0)
    }

    /// Holds each fitted air change at half and at double, and searches the other fitted values again. Both
    /// ends have to sit further from the best curve than the sensor's stated error, or that air change could
    /// be anything in between and past it.
    static func airChangesArePinnedDown(model: Caimira.CO2DataModel, fit: Caimira.CO2DataModel.Fit) -> Bool {
        let count = Double(model.concentrations.count)
        let best = fit.misfit / count.squareRoot()
        let margin = sensorErrorPPM(atAverage: model.concentrations.reduce(0, +) / count)
        return fit.airChanges.indices.allSatisfy { index in
            [0.5, 2].allSatisfy { factor in
                let held = heldMisfit(model: model, fit: fit, index: index, airChange: fit.airChanges[index] * factor) / count.squareRoot()
                return gapPPM(held: held, best: best) > margin
            }
        }
    }

    /// The best misfit with one air change held: the exhalation and the other air changes stay free.
    private static func heldMisfit(model: Caimira.CO2DataModel, fit: Caimira.CO2DataModel.Fit, index: Int, airChange: Double) -> Double {
        var others = fit.airChanges
        others.remove(at: index)
        func misfit(_ x: [Double]) -> Double {
            // As in the fit: the search must reject a step onto no breath at all.
            if x[0] == 0 { return .nan }
            var airChanges = Array(x[1...])
            airChanges.insert(airChange, at: index)
            let curve = model.predicted(exhalationRate: x[0], airChanges: airChanges)
            return zip(model.concentrations, curve).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
        }
        return Caimira.PowellMinimizer.minimize(misfit, start: [fit.exhalationRate] + others, xtol: 1e-3).value
    }

    /// CAiMIRA's Monte Carlo: one infected person and the others in the room for the whole time, seated,
    /// talking a third of it, no masks, the fitted air, the original virus's distributions.
    public static func infectionRisk(volume: Double, ventilationTimes: [Double], airChanges: [Double], hours: Double, exposed: Int,
                                     samples: Int = riskSamples, seed: UInt64 = riskSeed) throws -> Double {
        typealias MC = Caimira.MonteCarlo
        guard let seated = MC.activityDistributions["Seated"], let noMask = MC.mask(named: "No mask"),
              let virus = MC.virusDistributions["SARS_CoV_2"],
              let expiration = MC.blendedExpiration(weights: ["Speaking": 1, "Breathing": 2]) else { return .nan }
        let present = Caimira.SpecificInterval([(0.0, hours)])
        let infected = MC.InfectedPopulation(number: .constant(1), presence: present, activity: seated, mask: noMask,
                                             hostImmunity: 0, virus: virus, expiration: expiration)
        let ventilation = Caimira.CustomVentilation(ventilationValue: try Caimira.PiecewiseConstant(transitionTimes: ventilationTimes, values: airChanges))
        let concentration = MC.ConcentrationModel(room: MC.Room(Caimira.Room(volume: Caimira.VectorisedFloat(volume))),
                                                  ventilation: ventilation, infected: infected)
        let people = MC.Population(number: .constant(exposed), presence: present, activity: seated, mask: noMask, hostImmunity: 0)
        var generator = Caimira.SeededGenerator(seed: seed)
        let model = try MC.ExposureModel(concentrationModel: concentration, exposed: people).build(samples, using: &generator)
        return model.individualInfectionProbability().mean
    }
}
