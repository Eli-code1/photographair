// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// The numbers CAiMIRA keeps in its `DataRegistry` (caimira.calculator.store.data_registry), the part the
    /// long-range model reads. Each value names its registry key.
    public enum Data {
        /// expiration_particle.particle_size_range.long_range: the aerosol diameters (microns) the
        /// long-range model integrates over.
        public static let longRangeMinimumDiameter = 0.1
        public static let longRangeMaximumDiameter = 20.0
        /// expiration_particle.particle_size_range.short_range (kept for part 2).
        public static let shortRangeMinimumDiameter = 0.1
        public static let shortRangeMaximumDiameter = 100.0

        /// expiration_particle.BLOmodel: the three lognormal modes of Johnson et al. (2011), the B, L and O
        /// modes: total concentration cn (cm^-3), the mean mu and the spread sigma of log(diameter).
        public static let bloConcentration = (B: 0.06, L: 0.2, O: 0.0010008)
        public static let bloMu = (B: 0.989541, L: 1.38629, O: 4.97673)
        public static let bloSigma = (B: 0.262364, L: 0.506818, O: 0.585005)

        /// expiration_particle.expiration_BLO_factors: how much of each mode each way of breathing makes.
        public static let expirationBLOFactors: [String: (B: Double, L: Double, O: Double)] = [
            "Breathing": (1, 0, 0),
            "Speaking": (1, 1, 1),
            "Singing": (1, 5, 5),
            "Shouting": (1, 5, 5),
        ]

        /// expiration_particle.particle.evaporation_factor: the diameter shrinks by this as soon as the
        /// droplet is in the air (Marr et al. 2018).
        public static let evaporationFactor = 0.3

        /// room: the indoor temperature (K) and humidity the form assumes.
        public static let roomInsideTemp = 293.0
        public static let roomHumidityWithHeating = 0.3
        public static let roomHumidityWithoutHeating = 0.5

        /// ventilation.natural.discharge_factor.sliding: the discharge coefficient of a sliding window.
        public static let slidingWindowDischargeCoefficient = 0.6
        /// ventilation.infiltration_ventilation: the air change (per hour) every room gets through its leaks.
        public static let infiltrationVentilation = 0.25

        /// concentration_model.virus_concentration_model.min_background_concentration.
        public static let minBackgroundConcentration = 0.0

        /// monte_carlo.sample_size: what the CAiMIRA calculator runs with.
        public static let monteCarloSampleSize = 250_000
    }
}
