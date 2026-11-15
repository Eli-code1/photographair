// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// CAiMIRA's `Cases`: the local incidence, for the chance that an infected person is in the room at all
    /// (the probabilistic exposure). Zeros mean no incidence data.
    public struct Cases: Equatable, Sendable {
        public var geographicPopulation: Int
        public var geographicCases: Int
        /// How many real cases each reported case stands for.
        public var ascertainmentBias: Int

        public init(geographicPopulation: Int = 0, geographicCases: Int = 0, ascertainmentBias: Int = 0) {
            self.geographicPopulation = geographicPopulation
            self.geographicCases = geographicCases
            self.ascertainmentBias = ascertainmentBias
        }

        /// `probability_random_individual`: the chance a random person of the area is infected.
        public func probabilityRandomIndividual(virus: Virus) -> Double {
            Double(geographicCases) * Double(virus.infectiousnessDays) * Double(ascertainmentBias) / Double(geographicPopulation)
        }

        /// `probability_meet_infected_person`: the chance that exactly `infected` of the `eventPopulation` are
        /// infected (the binomial, as scipy's `binom.pmf`).
        public func probabilityMeetInfectedPerson(virus: Virus, infected: Int, eventPopulation: Int) -> Double {
            let p = probabilityRandomIndividual(virus: virus)
            return Caimira.binomialProbability(successes: infected, trials: eventPopulation, probability: p)
        }
    }

    /// The binomial probability mass, through log-gamma so large counts do not overflow.
    static func binomialProbability(successes k: Int, trials n: Int, probability p: Double) -> Double {
        if k < 0 || k > n { return 0 }
        if p <= 0 { return k == 0 ? 1 : 0 }
        if p >= 1 { return k == n ? 1 : 0 }
        let logChoose = lgamma(Double(n) + 1) - lgamma(Double(k) + 1) - lgamma(Double(n - k) + 1)
        return exp(logChoose + Double(k) * log(p) + Double(n - k) * log(1 - p))
    }
}
