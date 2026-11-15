// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// CAiMIRA's `ExposureModel`: what one member of the exposed group breathes in from the concentration,
    /// the dose that stays in the airways, and the probability of infection by the exponential dose response
    /// with the host's immunity. Part 1 has the long-range part only: `concentration` and
    /// `depositedExposure` are the long-range ones; the short-range jet (part 2) will add to them.
    public struct ExposureModel: Sendable {
        /// `concentration_model`: one per infected group (several when groups come and go).
        public var concentrationModels: [ConcentrationModel]
        public var exposed: Population
        public var geographicalData: Cases
        /// `exposed_to_short_range`: how many of the exposed also have short-range interactions (part 2).
        public var exposedToShortRange: Int

        public init(concentrationModels: [ConcentrationModel], exposed: Population, geographicalData: Cases = Cases(),
                    exposedToShortRange: Int = 0) throws {
            guard let first = concentrationModels.first else { throw ModelError.notImplemented("an exposure model needs a concentration model") }
            if concentrationModels.contains(where: { $0.virus != first.virus }) { throw ModelError.differentViruses }
            if concentrationModels.contains(where: { $0.room != first.room }) { throw ModelError.differentRooms }
            // `__post_init__`: when the diameters are sampled, the Monte Carlo integration over them needs the
            // other parts of the removal rate (ventilation, decay) to be single numbers.
            for model in concentrationModels {
                let diameterIsSampled = model.infected.particle.diameter.map { !$0.isScalar } ?? false
                if diameterIsSampled {
                    let room = model.room
                    let otherPartsAreScalar = model.stateChangeTimes.allSatisfy { time in
                        (model.virus.decayConstant(humidity: room.humidity, insideTemp: room.insideTemp.value(time))
                            + model.ventilation.airExchange(room: room, time: time)).isScalar
                    }
                    if !otherPartsAreScalar { throw ModelError.diameterAndRemovalBothVectorised }
                }
            }
            guard case .constant = exposed.number, exposed.presence != nil else { throw ModelError.exposedNotStatic }
            self.concentrationModels = concentrationModels
            self.exposed = exposed
            self.geographicalData = geographicalData
            self.exposedToShortRange = exposedToShortRange
        }

        public init(concentrationModel: ConcentrationModel, exposed: Population, geographicalData: Cases = Cases(),
                    exposedToShortRange: Int = 0) throws {
            try self.init(concentrationModels: [concentrationModel], exposed: exposed, geographicalData: geographicalData,
                          exposedToShortRange: exposedToShortRange)
        }

        public var identifier: String { exposed.identifier }
        /// `repeats`: how many times the event happens.
        public var repeats: Int { 1 }
        public var virus: Virus { concentrationModels[0].virus }
        public var room: Room { concentrationModels[0].room }

        /// The exposed's number, which the init made sure is a constant.
        public var exposedNumber: Int {
            if case .constant(let count) = exposed.number { return count }
            return 0
        }

        /// `population_state_change_times`: when the exposed or any infected group comes or goes.
        public func populationStateChangeTimes() -> [Double] {
            var times = exposed.presenceInterval().transitionTimes()
            for model in concentrationModels {
                times.formUnion(model.infected.presenceInterval().transitionTimes())
            }
            return times.sorted()
        }

        /// `long_range_fraction_deposited`: the share of the breathed in droplets that stay in the airways.
        public func longRangeFractionDeposited(_ model: ConcentrationModel) -> VectorisedFloat {
            model.infectedFractionDeposited()
        }

        /// `_long_range_normed_exposure_between_bounds`: the integral of the normalised concentration over the
        /// part of [time1, time2] in which the exposed are in the room.
        public func longRangeNormedExposureBetweenBounds(_ model: ConcentrationModel, time1: Double, time2: Double) -> VectorisedFloat {
            var exposure = VectorisedFloat(0)
            for bounds in exposed.presenceInterval().boundaries() {
                let start = bounds.start
                let stop = bounds.end
                if stop < time1 {
                    continue
                } else if start > time2 {
                    break
                } else if start <= time1 && time2 <= stop {
                    exposure = exposure + model.normedIntegratedConcentration(start: time1, stop: time2)
                } else if start <= time1 && stop < time2 {
                    exposure = exposure + model.normedIntegratedConcentration(start: time1, stop: stop)
                } else if time1 < start && time2 <= stop {
                    exposure = exposure + model.normedIntegratedConcentration(start: start, stop: time2)
                } else if time1 <= start && stop < time2 {
                    exposure = exposure + model.normedIntegratedConcentration(start: start, stop: stop)
                }
            }
            return exposure
        }

        /// `long_range_concentration`: the virus concentration in the room at a time, averaged over the
        /// droplet diameters (each infected group's own average, then the sum).
        public func longRangeConcentration(time: Double) -> Double {
            concentrationModels.reduce(0) { $0 + $1.concentration(time: time).mean }
        }

        /// `concentration`: the concentration the exposed meet. Long range only in part 1.
        public func concentration(time: Double) -> Double {
            longRangeConcentration(time: time)
        }

        /// `long_range_deposited_exposure_between_bounds`: the virions that stay in one exposed person's airways
        /// between two times. The diameter-dependent parts (the integral, the aerosol volume and the deposited
        /// share) are averaged over the sampled diameters first, then the diameter-independent emission, the
        /// inhalation rate and the mask come in.
        public func longRangeDepositedExposureBetweenBounds(time1: Double, time2: Double) -> VectorisedFloat {
            var deposited = VectorisedFloat(0)
            for model in concentrationModels {
                let diameter = model.infected.particle.diameter
                let fractionDeposited = longRangeFractionDeposited(model)
                let aerosols = model.infectedAerosols()
                let emissionPerAerosol = model.infectedEmissionRatePerAerosolPerPerson()
                let normedExposure = longRangeNormedExposureBetweenBounds(model, time1: time1, time2: time2)
                let integrated: VectorisedFloat
                if let diameter, !diameter.isScalar {
                    integrated = VectorisedFloat((normedExposure * aerosols * fractionDeposited).mean)
                } else {
                    integrated = normedExposure * aerosols * fractionDeposited
                }
                deposited = deposited + integrated * emissionPerAerosol * exposed.activity.inhalationRate
                    * (1 - exposed.mask.inhaleEfficiency())
            }
            return deposited
        }

        /// `deposited_exposure_between_bounds`: long range only in part 1.
        public func depositedExposureBetweenBounds(time1: Double, time2: Double) -> VectorisedFloat {
            longRangeDepositedExposureBetweenBounds(time1: time1, time2: time2)
        }

        /// `deposited_exposure`: the dose over the exposed's whole presence, in virions (per m3 of lung, as
        /// CAiMIRA puts it), summed stretch by stretch between the population changes.
        public func depositedExposure(shortRange: Bool = true) -> VectorisedFloat {
            let times = populationStateChangeTimes()
            var total = VectorisedFloat(0)
            for index in 0..<max(times.count - 1, 0) {
                total = total + (shortRange
                    ? depositedExposureBetweenBounds(time1: times[index], time2: times[index + 1])
                    : longRangeDepositedExposureBetweenBounds(time1: times[index], time2: times[index + 1]))
            }
            return total * Double(repeats)
        }

        /// The exponential dose response: the probability (in percent) of infection from a dose, with the
        /// exposed's immunity, the infectious dose (ID50 to ID63 through 1/ln 2) and the variant's factor.
        public func infectionProbability(dose: VectorisedFloat) -> VectorisedFloat {
            let infectiousDose = (1 / Foundation.log(2.0)) * virus.infectiousDose
            return (1 - VectorisedFloat.exp(-((dose * (1 - exposed.hostImmunity)) / (infectiousDose * virus.transmissibilityFactor)))) * 100
        }

        /// `individual_infection_probability`: the chance, in percent, that one of the exposed gets infected.
        public func individualInfectionProbability(shortRange: Bool = true) -> VectorisedFloat {
            infectionProbability(dose: depositedExposure(shortRange: shortRange))
        }

        /// `total_probability_rule`: the chance of at least one new infection, counting the chance that any of
        /// the people present is infected to begin with (from the local incidence). Zero without incidence data.
        public func totalProbabilityRule() throws -> Double {
            if concentrationModels.count > 1 {
                throw ModelError.notImplemented("Cannot compute total probability (including incidence rate) with dynamic occupancy")
            }
            guard case .constant(let infectedNumber) = concentrationModels[0].infected.number else {
                throw ModelError.notImplemented("Cannot compute total probability (including incidence rate) with dynamic occupancy")
            }
            guard geographicalData.geographicPopulation != 0, geographicalData.geographicCases != 0 else { return 0 }
            var sum = 0.0
            let totalPeople = infectedNumber + exposedNumber
            // Beyond ten infected at once the extra probability is negligible; CAiMIRA stops there.
            let maxInfected = min(totalPeople, 10)
            for numberInfected in 1...max(maxInfected, 1) {
                let model = try replacingInfected(number: .constant(numberInfected), presence: concentrationModels[0].infected.presence)
                let individual = model.individualInfectionProbability().mean / 100
                let others = totalPeople - numberInfected
                let atLeastOne = 1 - Foundation.pow(1 - individual, Double(others))
                sum += atLeastOne * geographicalData.probabilityMeetInfectedPerson(virus: virus, infected: numberInfected, eventPopulation: totalPeople)
            }
            return sum * 100
        }

        /// `expected_new_cases`: the probability times the number exposed (long range for those without
        /// short-range interactions, both for those with).
        public func expectedNewCases() -> VectorisedFloat {
            let longRange = individualInfectionProbability(shortRange: false) / 100 * Double(exposedNumber - exposedToShortRange)
            let shortRange = individualInfectionProbability(shortRange: true) / 100 * Double(exposedToShortRange)
            return longRange + shortRange
        }

        /// `reproduction_number`: the new cases one infected person would cause, keeping the presence.
        public func reproductionNumber() throws -> VectorisedFloat {
            if concentrationModels.count > 1 {
                throw ModelError.notImplemented("yet to implement dynamic infected for the reproduction number")
            }
            let infected = concentrationModels[0].infected
            if case .constant(1) = infected.number { return expectedNewCases() }
            let single = try replacingInfected(number: .constant(1), presence: infected.presenceInterval())
            return single.expectedNewCases()
        }

        /// `replace_concentration_model_properties` for the infected's number and presence.
        func replacingInfected(number: Occupancy, presence: (any Interval)?) throws -> ExposureModel {
            let models = try concentrationModels.map { model in
                model.replacing(infected: try model.infected.replacing(number: number, presence: presence))
            }
            return try ExposureModel(concentrationModels: models, exposed: exposed, geographicalData: geographicalData,
                                     exposedToShortRange: exposedToShortRange)
        }
    }
}
