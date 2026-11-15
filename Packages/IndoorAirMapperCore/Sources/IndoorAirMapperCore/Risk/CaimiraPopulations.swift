// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// How many people a population has: CAiMIRA's `number: Union[int, IntPiecewiseConstant]`. A constant
    /// number comes with a presence interval; a varying number carries its own times.
    public enum Occupancy: Equatable, Sendable {
        case constant(Int)
        case varying(IntPiecewiseConstant)
    }

    /// What CAiMIRA's `SimplePopulation` gives every population: who they are, how many, when they are in the
    /// room and what they are doing.
    public protocol PopulationModel: Sendable {
        var identifier: String { get }
        var number: Occupancy { get }
        var presence: (any Interval)? { get }
        var activity: Activity { get }
    }

    /// CAiMIRA's `SimplePopulation`: a group of people who all behave the same (the CO2 emitters, in part 2).
    public struct SimplePopulation: PopulationModel, Sendable {
        public var identifier: String
        public var number: Occupancy
        public var presence: (any Interval)?
        public var activity: Activity

        public init(identifier: String = "", number: Occupancy, presence: (any Interval)?, activity: Activity) throws {
            try Caimira.checkPresence(number: number, presence: presence)
            self.identifier = identifier
            self.number = number
            self.presence = presence
            self.activity = activity
        }
    }

    /// CAiMIRA's `Population`: a group with a mask and a host immunity (the share of virions their immunity
    /// renders harmless).
    public struct Population: PopulationModel, Sendable {
        public var identifier: String
        public var number: Occupancy
        public var presence: (any Interval)?
        public var activity: Activity
        public var mask: Mask
        public var hostImmunity: Double

        public init(identifier: String = "", number: Occupancy, presence: (any Interval)?, activity: Activity,
                    mask: Mask, hostImmunity: Double) throws {
            try Caimira.checkPresence(number: number, presence: presence)
            self.identifier = identifier
            self.number = number
            self.presence = presence
            self.activity = activity
            self.mask = mask
            self.hostImmunity = hostImmunity
        }
    }

    /// CAiMIRA's `InfectedPopulation` and `EmittingPopulation` (both `_PopulationWithVirus`): the group that
    /// emits virus, with how they breathe out aerosol, or a known emission rate per person instead.
    public struct InfectedPopulation: PopulationModel, Sendable {
        /// What the infected give off: aerosol by a way of breathing (CAiMIRA's `InfectedPopulation`), or a
        /// known rate in virions per hour per person (`EmittingPopulation`, for superspreading events).
        public enum Emission: Sendable {
            case expiration(any ExpirationModel)
            case knownIndividualEmissionRate(Double)
        }

        public var identifier: String
        public var number: Occupancy
        public var presence: (any Interval)?
        public var activity: Activity
        public var mask: Mask
        public var hostImmunity: Double
        public var virus: Virus
        public var emission: Emission

        public init(identifier: String = "", number: Occupancy, presence: (any Interval)?, activity: Activity,
                    mask: Mask, hostImmunity: Double, virus: Virus, emission: Emission) throws {
            try Caimira.checkPresence(number: number, presence: presence)
            self.identifier = identifier
            self.number = number
            self.presence = presence
            self.activity = activity
            self.mask = mask
            self.hostImmunity = hostImmunity
            self.virus = virus
            self.emission = emission
        }

        /// The group breathing out a way of breathing: CAiMIRA's `InfectedPopulation`.
        public init(identifier: String = "", number: Occupancy, presence: (any Interval)?, activity: Activity,
                    mask: Mask, hostImmunity: Double, virus: Virus, expiration: any ExpirationModel) throws {
            try self.init(identifier: identifier, number: number, presence: presence, activity: activity, mask: mask,
                          hostImmunity: hostImmunity, virus: virus, emission: .expiration(expiration))
        }

        /// The way of breathing, when the emission is one.
        public var expiration: (any ExpirationModel)? {
            if case .expiration(let expiration) = emission { return expiration }
            return nil
        }

        /// `fraction_of_infectious_virus`: viable share times what the host's immunity leaves; 1 for a known
        /// emission rate.
        public func fractionOfInfectiousVirus() -> VectorisedFloat {
            switch emission {
            case .expiration: return virus.viableToRNARatio * (1 - hostImmunity)
            case .knownIndividualEmissionRate: return VectorisedFloat(1)
            }
        }

        /// `aerosols`: the aerosol volume per volume of breathed out air (mL per cm3); 1 for a known rate.
        public func aerosols() -> VectorisedFloat {
            switch emission {
            case .expiration(let expiration): return expiration.aerosols(mask: mask)
            case .knownIndividualEmissionRate: return VectorisedFloat(1)
            }
        }

        /// `emission_rate_per_aerosol_per_person_when_present`: the diameter-independent part of the emission,
        /// in (virions.cm3)/(mL.h): viral load times the exhalation rate (m3/h to cm3/h) times the infectious
        /// fraction; or the known rate itself.
        public func emissionRatePerAerosolPerPersonWhenPresent() -> VectorisedFloat {
            switch emission {
            case .expiration:
                return virus.viralLoadInSputum * activity.exhalationRate * fractionOfInfectiousVirus() * 1e6
            case .knownIndividualEmissionRate(let rate):
                return VectorisedFloat(rate)
            }
        }

        /// `emission_rate_per_person_when_present`, in virions per hour.
        public func emissionRatePerPersonWhenPresent() -> VectorisedFloat {
            emissionRatePerAerosolPerPersonWhenPresent() * aerosols()
        }

        /// `emission_rate`: the whole group's emission at a time; zero when nobody is in.
        public func emissionRate(time: Double) -> VectorisedFloat {
            if !personPresent(time) { return VectorisedFloat(0) }
            return emissionRatePerPersonWhenPresent() * Double(peoplePresent(time))
        }

        /// `particle`: the droplet of the way of breathing, or the average droplet for a known rate.
        public var particle: Particle {
            switch emission {
            case .expiration(let expiration): return expiration.particle
            case .knownIndividualEmissionRate: return Particle()
            }
        }

        /// The same group with another number and presence (`dataclasses.replace`).
        public func replacing(number: Occupancy, presence: (any Interval)?) throws -> InfectedPopulation {
            try InfectedPopulation(identifier: identifier, number: number, presence: presence, activity: activity, mask: mask,
                                   hostImmunity: hostImmunity, virus: virus, emission: emission)
        }
    }

    /// `SimplePopulation.__post_init__`: a constant number needs an interval, a varying number none.
    static func checkPresence(number: Occupancy, presence: (any Interval)?) throws {
        switch number {
        case .constant: if presence == nil { throw ModelError.populationPresence }
        case .varying: if presence != nil { throw ModelError.populationPresence }
        }
    }
}

extension Caimira.PopulationModel {
    /// `presence_interval`: the given interval, or the times of the varying number.
    public func presenceInterval() -> any Caimira.Interval {
        if let presence { return presence }
        if case .varying(let counts) = number { return counts.interval() }
        preconditionFailure("a population has a presence or a varying number")
    }

    /// `person_present`: whether anyone is in at the time.
    public func personPresent(_ time: Double) -> Bool {
        switch number {
        case .constant: return presence?.triggered(time) ?? false
        case .varying(let counts): return counts.value(time) != 0
        }
    }

    /// `people_present`: how many are in at the time.
    public func peoplePresent(_ time: Double) -> Int {
        switch number {
        case .constant(let count): return personPresent(time) ? count : 0
        case .varying(let counts): return counts.value(time)
        }
    }
}
