// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// CAiMIRA's `Virus` and its one concrete kind `SARSCoV2`: the viral load in sputum (RNA copies per mL),
    /// the dose that infects half (RNA copies), the share of RNA copies that are viable virus, how much more
    /// transmissible the variant is, and how many days an infected person is contagious. The half-life in air
    /// is the Dabisch et al. (2020) formula from temperature and humidity, capped at 6.43 hours.
    public struct Virus: Equatable, Sendable {
        public var viralLoadInSputum: VectorisedFloat
        public var infectiousDose: VectorisedFloat
        public var viableToRNARatio: VectorisedFloat
        public var transmissibilityFactor: Double
        public var infectiousnessDays: Int

        public init(viralLoadInSputum: VectorisedFloat, infectiousDose: VectorisedFloat, viableToRNARatio: VectorisedFloat,
                    transmissibilityFactor: Double, infectiousnessDays: Int = 14) {
            self.viralLoadInSputum = viralLoadInSputum
            self.infectiousDose = infectiousDose
            self.viableToRNARatio = viableToRNARatio
            self.transmissibilityFactor = transmissibilityFactor
            self.infectiousnessDays = infectiousnessDays
        }

        /// `SARSCoV2.halflife` in hours: humidity from 0 to 1, temperature in Kelvin.
        public func halflife(humidity: VectorisedFloat, insideTemp: VectorisedFloat) -> VectorisedFloat {
            let celsius = insideTemp - 273.15
            let rate = 0.16030 + 0.04018 * ((celsius - 20.615) / 10.585)
                + 0.02176 * ((humidity * 100 - 45.235) / 28.665)
                - 0.14369
                - 0.02636 * (celsius - 20.615) / 10.585
            let computed = (Foundation.log(2.0) / rate) / 60
            return computed.map { $0 <= 0 ? 6.43 : Swift.min(6.43, $0) }
        }

        /// `Virus.decay_constant`: the inactivation per hour.
        public func decayConstant(humidity: VectorisedFloat, insideTemp: VectorisedFloat) -> VectorisedFloat {
            Foundation.log(2.0) / halflife(humidity: humidity, insideTemp: insideTemp)
        }

        /// CAiMIRA's `Virus.types`: the fixed presets (used by its Expert app and tests). The calculator
        /// samples the distributions in `MonteCarlo.virusDistributions` instead.
        public static let types: [String: Virus] = [
            "SARS_CoV_2": Virus(viralLoadInSputum: VectorisedFloat(1e9), infectiousDose: VectorisedFloat(50), viableToRNARatio: VectorisedFloat(0.5), transmissibilityFactor: 1.0),
            "SARS_CoV_2_ALPHA": Virus(viralLoadInSputum: VectorisedFloat(1e9), infectiousDose: VectorisedFloat(50), viableToRNARatio: VectorisedFloat(0.5), transmissibilityFactor: 0.78),
            "SARS_CoV_2_BETA": Virus(viralLoadInSputum: VectorisedFloat(1e9), infectiousDose: VectorisedFloat(50), viableToRNARatio: VectorisedFloat(0.5), transmissibilityFactor: 0.8),
            "SARS_CoV_2_GAMMA": Virus(viralLoadInSputum: VectorisedFloat(1e9), infectiousDose: VectorisedFloat(50), viableToRNARatio: VectorisedFloat(0.5), transmissibilityFactor: 0.72),
            "SARS_CoV_2_DELTA": Virus(viralLoadInSputum: VectorisedFloat(1e9), infectiousDose: VectorisedFloat(50), viableToRNARatio: VectorisedFloat(0.5), transmissibilityFactor: 0.51),
            "SARS_CoV_2_OMICRON": Virus(viralLoadInSputum: VectorisedFloat(1e9), infectiousDose: VectorisedFloat(50), viableToRNARatio: VectorisedFloat(0.5), transmissibilityFactor: 0.2),
        ]
    }

    /// CAiMIRA's `Mask`: how much a mask filters when breathing in, when breathing out (given, or from the
    /// droplet size with the leak measurements of Asadi 2020), and a global factor on the outward value.
    public struct Mask: Equatable, Sendable {
        public var etaInhale: VectorisedFloat
        public var etaExhale: VectorisedFloat?
        public var factorExhale: Double

        public init(etaInhale: VectorisedFloat, etaExhale: VectorisedFloat? = nil, factorExhale: Double = 1) {
            self.etaInhale = etaInhale
            self.etaExhale = etaExhale
            self.factorExhale = factorExhale
        }

        /// `Mask.exhale_efficiency`: diameter in microns.
        public func exhaleEfficiency(diameter: VectorisedFloat) -> VectorisedFloat {
            if let etaExhale { return etaExhale }
            return diameter.map { d -> Double in
                let efficiency: Double
                if d < 0.5 {
                    efficiency = 0
                } else if d < 0.94614 {
                    efficiency = 0.5893 * d + 0.1546
                } else if d < 3 {
                    efficiency = 0.0509 * d + 0.664
                } else {
                    efficiency = 0.8167
                }
                return efficiency * factorExhale
            }
        }

        /// `Mask.inhale_efficiency`.
        public func inhaleEfficiency() -> VectorisedFloat { etaInhale }

        /// CAiMIRA's `Mask.types`: the fixed presets.
        public static let types: [String: Mask] = [
            "No mask": Mask(etaInhale: VectorisedFloat(0), etaExhale: VectorisedFloat(0)),
            "Type I": Mask(etaInhale: VectorisedFloat(0.5)),
            "FFP2": Mask(etaInhale: VectorisedFloat(0.865)),
            "Cloth": Mask(etaInhale: VectorisedFloat(0.225), etaExhale: VectorisedFloat(0.35)),
        ]
    }

    /// CAiMIRA's `Particle`: an aerosol droplet of a diameter in microns, or the average droplet when no
    /// diameter is given.
    public struct Particle: Equatable, Sendable {
        public var diameter: VectorisedFloat?

        public init(diameter: VectorisedFloat? = nil) { self.diameter = diameter }

        /// `Particle.settling_velocity` in m/s: the speed at which the droplet falls to the floor, from its
        /// diameter after evaporation; 1.88e-4 m/s (a 2.5 micron droplet) when no diameter is given.
        public func settlingVelocity(evaporationFactor: Double = 0.3) -> VectorisedFloat {
            guard let diameter else { return VectorisedFloat(1.88e-4) }
            return 1.88e-4 * VectorisedFloat.pow(diameter * evaporationFactor / 2.5, 2)
        }

        /// `Particle.fraction_deposited`: the share of inhaled droplets that stay in the airways (Hinds 1999),
        /// from the diameter after evaporation; 0.6 when no diameter is given.
        public func fractionDeposited(evaporationFactor: Double = 0.3) -> VectorisedFloat {
            guard let diameter else { return VectorisedFloat(0.6) }
            return diameter.map { raw -> Double in
                let d = raw * evaporationFactor
                let inhalable = 1 - 0.5 * (1 - (1 / (1 + 0.00076 * Foundation.pow(d, 2.8))))
                return inhalable * (0.0587
                    + 0.911 / (1 + Foundation.exp(4.77 + 1.485 * Foundation.log(d)))
                    + 0.943 / (1 + Foundation.exp(0.508 - 2.58 * Foundation.log(d))))
            }
        }
    }
}
