// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// CAiMIRA's `caimira.calculator.models.monte_carlo`: the same models with distributions in place of
    /// numbers, and `build` to sample them into one vectorised deterministic model. CAiMIRA generates these
    /// classes from the model dataclasses at import; here each is written out.
    public enum MonteCarlo {
        /// `monte_carlo.Room`.
        public struct Room: Sendable {
            public var volume: Sampleable
            public var insideTemp: PiecewiseConstant
            public var humidity: Sampleable
            public var capacity: Int?

            public init(volume: Sampleable, insideTemp: PiecewiseConstant = .constant(293), humidity: Sampleable = .value(VectorisedFloat(0.5)), capacity: Int? = nil) {
                self.volume = volume
                self.insideTemp = insideTemp
                self.humidity = humidity
                self.capacity = capacity
            }

            public init(_ room: Caimira.Room) {
                self.init(volume: .value(room.volume), insideTemp: room.insideTemp, humidity: .value(room.humidity), capacity: room.capacity)
            }

            public func build(_ size: Int, using generator: inout SeededGenerator) -> Caimira.Room {
                Caimira.Room(volume: volume.samples(size, using: &generator), insideTemp: insideTemp,
                             humidity: humidity.samples(size, using: &generator), capacity: capacity)
            }
        }

        /// `monte_carlo.SARSCoV2`.
        public struct Virus: Sendable {
            public var viralLoadInSputum: Sampleable
            public var infectiousDose: Sampleable
            public var viableToRNARatio: Sampleable
            public var transmissibilityFactor: Double
            public var infectiousnessDays: Int

            public init(viralLoadInSputum: Sampleable, infectiousDose: Sampleable, viableToRNARatio: Sampleable,
                        transmissibilityFactor: Double, infectiousnessDays: Int = 14) {
                self.viralLoadInSputum = viralLoadInSputum
                self.infectiousDose = infectiousDose
                self.viableToRNARatio = viableToRNARatio
                self.transmissibilityFactor = transmissibilityFactor
                self.infectiousnessDays = infectiousnessDays
            }

            public init(_ virus: Caimira.Virus) {
                self.init(viralLoadInSputum: .value(virus.viralLoadInSputum), infectiousDose: .value(virus.infectiousDose),
                          viableToRNARatio: .value(virus.viableToRNARatio), transmissibilityFactor: virus.transmissibilityFactor,
                          infectiousnessDays: virus.infectiousnessDays)
            }

            public func build(_ size: Int, using generator: inout SeededGenerator) -> Caimira.Virus {
                Caimira.Virus(viralLoadInSputum: viralLoadInSputum.samples(size, using: &generator),
                              infectiousDose: infectiousDose.samples(size, using: &generator),
                              viableToRNARatio: viableToRNARatio.samples(size, using: &generator),
                              transmissibilityFactor: transmissibilityFactor, infectiousnessDays: infectiousnessDays)
            }
        }

        /// `monte_carlo.Mask`.
        public struct Mask: Sendable {
            public var etaInhale: Sampleable
            public var etaExhale: Sampleable?
            public var factorExhale: Double

            public init(etaInhale: Sampleable, etaExhale: Sampleable? = nil, factorExhale: Double = 1) {
                self.etaInhale = etaInhale
                self.etaExhale = etaExhale
                self.factorExhale = factorExhale
            }

            public init(_ mask: Caimira.Mask) {
                self.init(etaInhale: .value(mask.etaInhale), etaExhale: mask.etaExhale.map { .value($0) }, factorExhale: mask.factorExhale)
            }

            public func build(_ size: Int, using generator: inout SeededGenerator) -> Caimira.Mask {
                Caimira.Mask(etaInhale: etaInhale.samples(size, using: &generator),
                             etaExhale: etaExhale?.samples(size, using: &generator), factorExhale: factorExhale)
            }
        }

        /// `monte_carlo.Expiration`: the diameter is sampled from the BLO distribution.
        public struct Expiration: Sendable {
            public var diameter: Sampleable
            public var cn: Double
            public var name: String?

            public init(diameter: Sampleable, cn: Double = 1, name: String? = nil) {
                self.diameter = diameter
                self.cn = cn
                self.name = name
            }

            public init(_ expiration: Caimira.Expiration) {
                self.init(diameter: .value(expiration.diameter), cn: expiration.cn, name: expiration.name)
            }

            public func build(_ size: Int, using generator: inout SeededGenerator) -> Caimira.Expiration {
                Caimira.Expiration(diameter: diameter.samples(size, using: &generator), cn: cn, name: name)
            }
        }

        /// `monte_carlo.Activity`: breathing in and out are drawn separately, as CAiMIRA draws them.
        public struct Activity: Sendable {
            public var inhalationRate: Sampleable
            public var exhalationRate: Sampleable

            public init(inhalationRate: Sampleable, exhalationRate: Sampleable) {
                self.inhalationRate = inhalationRate
                self.exhalationRate = exhalationRate
            }

            public init(_ activity: Caimira.Activity) {
                self.init(inhalationRate: .value(activity.inhalationRate), exhalationRate: .value(activity.exhalationRate))
            }

            public func build(_ size: Int, using generator: inout SeededGenerator) -> Caimira.Activity {
                Caimira.Activity(inhalationRate: inhalationRate.samples(size, using: &generator),
                                 exhalationRate: exhalationRate.samples(size, using: &generator))
            }
        }

        /// `monte_carlo.Population`.
        public struct Population: Sendable {
            public var identifier: String
            public var number: Occupancy
            public var presence: (any Interval)?
            public var activity: Activity
            public var mask: Mask
            public var hostImmunity: Double

            public init(identifier: String = "", number: Occupancy, presence: (any Interval)?, activity: Activity, mask: Mask, hostImmunity: Double) {
                self.identifier = identifier
                self.number = number
                self.presence = presence
                self.activity = activity
                self.mask = mask
                self.hostImmunity = hostImmunity
            }

            public func build(_ size: Int, using generator: inout SeededGenerator) throws -> Caimira.Population {
                try Caimira.Population(identifier: identifier, number: number, presence: presence,
                                       activity: activity.build(size, using: &generator), mask: mask.build(size, using: &generator),
                                       hostImmunity: hostImmunity)
            }
        }

        /// `monte_carlo.InfectedPopulation`.
        public struct InfectedPopulation: Sendable {
            public var identifier: String
            public var number: Occupancy
            public var presence: (any Interval)?
            public var activity: Activity
            public var mask: Mask
            public var hostImmunity: Double
            public var virus: Virus
            public var expiration: Expiration

            public init(identifier: String = "", number: Occupancy, presence: (any Interval)?, activity: Activity, mask: Mask,
                        hostImmunity: Double, virus: Virus, expiration: Expiration) {
                self.identifier = identifier
                self.number = number
                self.presence = presence
                self.activity = activity
                self.mask = mask
                self.hostImmunity = hostImmunity
                self.virus = virus
                self.expiration = expiration
            }

            public func build(_ size: Int, using generator: inout SeededGenerator) throws -> Caimira.InfectedPopulation {
                try Caimira.InfectedPopulation(identifier: identifier, number: number, presence: presence,
                                               activity: activity.build(size, using: &generator), mask: mask.build(size, using: &generator),
                                               hostImmunity: hostImmunity, virus: virus.build(size, using: &generator),
                                               expiration: expiration.build(size, using: &generator))
            }
        }

        /// `monte_carlo.ConcentrationModel`. The ventilation stays as given (the calculator does not sample it).
        public struct ConcentrationModel: Sendable {
            public var room: Room
            public var ventilation: any VentilationModel
            public var infected: InfectedPopulation
            public var evaporationFactor: Double

            public init(room: Room, ventilation: any VentilationModel, infected: InfectedPopulation, evaporationFactor: Double = Data.evaporationFactor) {
                self.room = room
                self.ventilation = ventilation
                self.infected = infected
                self.evaporationFactor = evaporationFactor
            }

            public func build(_ size: Int, using generator: inout SeededGenerator) throws -> Caimira.ConcentrationModel {
                let builtRoom = room.build(size, using: &generator)
                let builtInfected = try infected.build(size, using: &generator)
                return Caimira.ConcentrationModel(room: builtRoom, ventilation: ventilation, infected: builtInfected, evaporationFactor: evaporationFactor)
            }
        }

        /// `monte_carlo.ExposureModel`: `build` is CAiMIRA's `build_model(size)`.
        public struct ExposureModel: Sendable {
            public var concentrationModels: [ConcentrationModel]
            public var exposed: Population
            public var geographicalData: Cases
            public var exposedToShortRange: Int

            public init(concentrationModels: [ConcentrationModel], exposed: Population, geographicalData: Cases = Cases(), exposedToShortRange: Int = 0) {
                self.concentrationModels = concentrationModels
                self.exposed = exposed
                self.geographicalData = geographicalData
                self.exposedToShortRange = exposedToShortRange
            }

            public init(concentrationModel: ConcentrationModel, exposed: Population, geographicalData: Cases = Cases(), exposedToShortRange: Int = 0) {
                self.init(concentrationModels: [concentrationModel], exposed: exposed, geographicalData: geographicalData, exposedToShortRange: exposedToShortRange)
            }

            public func build(_ size: Int, using generator: inout SeededGenerator) throws -> Caimira.ExposureModel {
                var built: [Caimira.ConcentrationModel] = []
                for model in concentrationModels {
                    built.append(try model.build(size, using: &generator))
                }
                return try Caimira.ExposureModel(concentrationModels: built, exposed: try exposed.build(size, using: &generator),
                                                 geographicalData: geographicalData, exposedToShortRange: exposedToShortRange)
            }
        }
    }
}

extension Caimira.MonteCarlo {
    /// CAiMIRA's `BLOmodel` (monte_carlo.data): the droplet size distribution of Johnson et al. (2011), three
    /// lognormal modes B, L and O, each scaled by a factor for the way of breathing.
    public struct BLOModel: Sendable {
        public var factors: (B: Double, L: Double, O: Double)

        public init(factors: (B: Double, L: Double, O: Double)) { self.factors = factors }

        private var modes: [(factor: Double, cn: Double, mu: Double, sigma: Double)] {
            [(factors.B, Caimira.Data.bloConcentration.B, Caimira.Data.bloMu.B, Caimira.Data.bloSigma.B),
             (factors.L, Caimira.Data.bloConcentration.L, Caimira.Data.bloMu.L, Caimira.Data.bloSigma.L),
             (factors.O, Caimira.Data.bloConcentration.O, Caimira.Data.bloMu.O, Caimira.Data.bloSigma.O)]
        }

        /// `BLOmodel.distribution`: the raw density at a diameter (microns).
        public func distribution(_ d: Double) -> Double {
            modes.reduce(0) { sum, mode in
                sum + (1 / d) * (mode.factor * mode.cn / (Foundation.sqrt(2 * Double.pi) * mode.sigma))
                    * Foundation.exp(-Foundation.pow(Foundation.log(d) - mode.mu, 2) / (2 * mode.sigma * mode.sigma))
            }
        }

        /// `BLOmodel.integrate`: the droplet count per cm3 between two diameters.
        public func integrate(_ dmin: Double, _ dmax: Double) -> Double {
            modes.reduce(0) { sum, mode in
                let ymin = (Foundation.log(dmin) - mode.mu) / (Foundation.sqrt(2.0) * mode.sigma)
                let ymax = (Foundation.log(dmax) - mode.mu) / (Foundation.sqrt(2.0) * mode.sigma)
                return sum + mode.factor * mode.cn * (erf(ymax) - erf(ymin)) / 2
            }
        }
    }

    /// `activity_distributions`: lognormal breathing rates (Henriques et al. 2022, table 3).
    public static let activityDistributions: [String: Activity] = {
        func lognormal(_ mean: Double, _ sd: Double) -> Activity {
            Activity(inhalationRate: .distribution(Caimira.LogNormal(meanGaussian: mean, standardDeviationGaussian: sd)),
                     exhalationRate: .distribution(Caimira.LogNormal(meanGaussian: mean, standardDeviationGaussian: sd)))
        }
        return [
            "Seated": lognormal(-0.6872121723362303, 0.10498338229297108),
            "Standing": lognormal(-0.5742377578494785, 0.09373162411398223),
            "Light activity": lognormal(0.21380242785625422, 0.09435378091059601),
            "Moderate activity": lognormal(0.551771330362601, 0.1894616357138137),
            "Heavy exercise": lognormal(1.1644665696723049, 0.21744554768657565),
        ]
    }()

    /// The Weibull of Chen et al. (2021) that `covid_overal_vl_data` is built on: shape 3.47, scale 7.01 over
    /// the base 10 log of the viral load.
    public enum ViralLoad {
        public static let shape = 3.47
        public static let scale = 7.01

        static func weibullQuantile(_ q: Double) -> Double {
            scale * Foundation.pow(-Foundation.log(1 - q), 1 / shape)
        }

        static func weibullDensity(_ x: Double) -> Double {
            (shape / scale) * Foundation.pow(x / scale, shape - 1) * Foundation.exp(-Foundation.pow(x / scale, shape))
        }

        /// `viral_load`: 30 points from the 1st to the 99th percentile.
        public static let grid: [Double] = {
            let start = weibullQuantile(0.01)
            let stop = weibullQuantile(0.99)
            return (0..<30).map { i in i == 29 ? stop : start + (stop - start) * Double(i) / 29 }
        }()

        /// `frequencies_pdf`: the density at the grid.
        public static let densities: [Double] = grid.map(weibullDensity)

        /// `np.interp` over the grid, zero outside it.
        public static func interpolatedDensity(_ x: Double) -> Double {
            if x < grid[0] || x > grid[grid.count - 1] { return 0 }
            var index = 0
            while index < grid.count - 2 && x > grid[index + 1] { index += 1 }
            let x0 = grid[index]
            let x1 = grid[index + 1]
            let fraction = x1 == x0 ? 0 : (x - x0) / (x1 - x0)
            return densities[index] + (densities[index + 1] - densities[index]) * fraction
        }

        /// `covid_overal_vl_data`: the log10 viral load between 2 and 10 following the Weibull density.
        public static let covidOverall = Caimira.LogCustom(bounds: (2, 10), function: { interpolatedDensity($0) }, maxFunction: 0.2)

        /// `symptomatic_vl_frequencies`: measured frequencies of the log10 viral load of symptomatic people
        /// (Henriques et al. 2022), smoothed with a 0.1 kernel.
        public static let symptomaticFrequencies = Caimira.LogCustomKernel(
            logVariable: [2.46032, 2.67431, 2.85434, 3.06155, 3.25856, 3.47256, 3.66957, 3.85979, 4.09927, 4.27081, 4.47631,
                          4.66653, 4.87204, 5.10302, 5.27456, 5.46478, 5.6533, 5.88428, 6.07281, 6.30549, 6.48552, 6.64856,
                          6.85407, 7.10373, 7.30075, 7.47229, 7.66081, 7.85782, 8.05653, 8.27053, 8.48453, 8.65607, 8.90573,
                          9.06878, 9.27429, 9.473, 9.66152, 9.87552],
            frequencies: [0.001206885, 0.007851618, 0.008078144, 0.01502491, 0.013258014, 0.018528495, 0.020053765, 0.021896167,
                          0.022047184, 0.018604005, 0.01547796, 0.018075445, 0.021503523, 0.022349217, 0.025097721, 0.032875078,
                          0.030594727, 0.032573045, 0.034717482, 0.034792991, 0.033267721, 0.042887485, 0.036846816, 0.03876473,
                          0.045016819, 0.040063473, 0.04883754, 0.043944602, 0.048142864, 0.041588741, 0.048762031, 0.027921732,
                          0.033871788, 0.022122693, 0.016927718, 0.008833228, 0.00478598, 0.002807662],
            kernelBandwidth: 0.1)
    }

    /// `viable_to_RNA_ratio_distribution`.
    public static let viableToRNARatioDistribution = Caimira.Uniform(low: 0.01, high: 0.6)
    /// `infectious_dose_distribution`.
    public static let infectiousDoseDistribution = Caimira.Uniform(low: 10, high: 100)

    /// `virus_distributions`: the overall viral load, the uniform infectious dose and viable share, and each
    /// variant's transmissibility factor.
    public static let virusDistributions: [String: Virus] = {
        func variant(_ transmissibility: Double) -> Virus {
            Virus(viralLoadInSputum: .distribution(ViralLoad.covidOverall),
                  infectiousDose: .distribution(infectiousDoseDistribution),
                  viableToRNARatio: .distribution(viableToRNARatioDistribution),
                  transmissibilityFactor: transmissibility, infectiousnessDays: 14)
        }
        return [
            "SARS_CoV_2": variant(1),
            "SARS_CoV_2_ALPHA": variant(0.78),
            "SARS_CoV_2_BETA": variant(0.8),
            "SARS_CoV_2_GAMMA": variant(0.72),
            "SARS_CoV_2_DELTA": variant(0.51),
            "SARS_CoV_2_OMICRON": variant(0.2),
        ]
    }()

    /// `mask_distributions`: uniform filtration ranges (Pan 2021, Booth 2013, Monn 2020).
    public static let maskDistributions: [String: Mask] = [
        "Type I": Mask(etaInhale: .distribution(Caimira.Uniform(low: 0.25, high: 0.80)), etaExhale: nil, factorExhale: 1),
        "FFP2": Mask(etaInhale: .distribution(Caimira.Uniform(low: 0.83, high: 0.91)), etaExhale: nil, factorExhale: 1),
        "Cloth": Mask(etaInhale: .distribution(Caimira.Uniform(low: 0.05, high: 0.40)),
                      etaExhale: .distribution(Caimira.Uniform(low: 0.20, high: 0.50)), factorExhale: 1),
    ]

    /// The mask the form gives: the preset "No mask", or the distribution by name.
    public static func mask(named name: String) -> Mask? {
        if name == "No mask" { return Mask(Caimira.Mask.types["No mask"]!) }
        return maskDistributions[name]
    }

    /// `expiration_distribution`: the droplet diameter drawn from the BLO density over 3000 points of the
    /// long-range (or short-range) size range, smoothed with a 0.1 micron kernel; cn is the density's integral.
    public static func expirationDistribution(factors: (B: Double, L: Double, O: Double), shortRange: Bool = false, name: String? = nil) -> Expiration {
        let dmin = shortRange ? Caimira.Data.shortRangeMinimumDiameter : Caimira.Data.longRangeMinimumDiameter
        let dmax = shortRange ? Caimira.Data.shortRangeMaximumDiameter : Caimira.Data.longRangeMaximumDiameter
        let points = 3000
        let scan = (0..<points).map { i in i == points - 1 ? dmax : dmin + (dmax - dmin) * Double(i) / Double(points - 1) }
        let blo = BLOModel(factors: factors)
        return Expiration(diameter: .distribution(Caimira.CustomKernel(variable: scan, frequencies: scan.map(blo.distribution), kernelBandwidth: 0.1)),
                          cn: blo.integrate(dmin, dmax), name: name)
    }

    /// `expiration_distributions`: one per way of breathing.
    public static func expirationDistribution(named name: String) -> Expiration? {
        guard let factors = Caimira.Data.expirationBLOFactors[name] else { return nil }
        return expirationDistribution(factors: factors)
    }

    /// `virus_validator.build_expiration` for a blend: the BLO factors averaged by the weights of each way of
    /// breathing (an office is Speaking 1, Breathing 2), then one distribution.
    public static func blendedExpiration(weights: [String: Double]) -> Expiration? {
        let total = weights.values.reduce(0, +)
        var blended = (B: 0.0, L: 0.0, O: 0.0)
        for (name, weight) in weights {
            guard let factors = Caimira.Data.expirationBLOFactors[name] else { return nil }
            blended.B += factors.B * weight / total
            blended.L += factors.L * weight / total
            blended.O += factors.O * weight / total
        }
        return expirationDistribution(factors: blended)
    }
}
