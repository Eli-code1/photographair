// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// CAiMIRA's `_ExpirationBase`: how a person breathes out aerosol.
    public protocol ExpirationModel: Sendable {
        /// The droplet this expiration makes (`_ExpirationBase.particle`).
        var particle: Particle { get }
        /// The volume of aerosol per volume of breathed out air, after the mask (mL per cm3).
        func aerosols(mask: Mask) -> VectorisedFloat
    }

    /// CAiMIRA's `Expiration`: aerosol of one droplet diameter (microns; vectorised when sampled from the
    /// BLO distribution), with `cn` the total droplet count per cm3 of breathed out air.
    public struct Expiration: ExpirationModel, Equatable, Sendable {
        public var diameter: VectorisedFloat
        public var cn: Double
        public var name: String?

        public init(diameter: VectorisedFloat, cn: Double = 1, name: String? = nil) {
            self.diameter = diameter
            self.cn = cn
            self.name = name
        }

        public var particle: Particle { Particle(diameter: diameter) }

        /// `Expiration.aerosols`: cn times the droplet volume times what the mask lets through, from
        /// microns cubed per cm3 to mL per cm3.
        public func aerosols(mask: Mask) -> VectorisedFloat {
            let volume = Double.pi * VectorisedFloat.pow(diameter, 3) / 6
            return cn * (volume * (1 - mask.exhaleEfficiency(diameter: diameter))) * 1e-12
        }

        /// CAiMIRA's `Expiration.types`: one equivalent diameter per way of breathing, chosen so the aerosol
        /// volume equals the BLO model's total between 0.1 and 30 microns. Fixed presets for its Expert app and
        /// tests; the calculator samples `MonteCarlo.expirationDistributions` instead.
        public static let types: [String: Expiration] = [
            "Breathing": Expiration(diameter: VectorisedFloat(1.3844)),
            "Speaking": Expiration(diameter: VectorisedFloat(5.8925)),
            "Shouting": Expiration(diameter: VectorisedFloat(10.0411)),
            "Singing": Expiration(diameter: VectorisedFloat(10.0411)),
        ]
    }

    /// CAiMIRA's `MultipleExpiration`: several ways of breathing, each the main one for a share of the time
    /// given by the weights. Only for single diameters.
    public struct MultipleExpiration: ExpirationModel, Equatable, Sendable {
        public var expirations: [Expiration]
        public var weights: [Double]

        public init(expirations: [Expiration], weights: [Double]) throws {
            guard expirations.count == weights.count else { throw ModelError.expirationWeights }
            guard expirations.allSatisfy({ $0.diameter.isScalar }) else { throw ModelError.expirationDiametersNotScalar }
            self.expirations = expirations
            self.weights = weights
        }

        public var particle: Particle { Particle() }

        public func aerosols(mask: Mask) -> VectorisedFloat {
            let total = weights.reduce(0, +)
            return zip(weights, expirations).reduce(VectorisedFloat(0)) { sum, pair in
                sum + pair.0 * pair.1.aerosols(mask: mask) / total
            }
        }
    }

    /// CAiMIRA's `Activity`: how much air a person breathes in and out, in m3/h.
    public struct Activity: Equatable, Sendable {
        public var inhalationRate: VectorisedFloat
        public var exhalationRate: VectorisedFloat

        public init(inhalationRate: VectorisedFloat, exhalationRate: VectorisedFloat) {
            self.inhalationRate = inhalationRate
            self.exhalationRate = exhalationRate
        }

        /// CAiMIRA's `Activity.types`: the fixed presets.
        public static let types: [String: Activity] = [
            "Seated": Activity(inhalationRate: VectorisedFloat(0.51), exhalationRate: VectorisedFloat(0.51)),
            "Standing": Activity(inhalationRate: VectorisedFloat(0.57), exhalationRate: VectorisedFloat(0.57)),
            "Light activity": Activity(inhalationRate: VectorisedFloat(1.25), exhalationRate: VectorisedFloat(1.25)),
            "Moderate activity": Activity(inhalationRate: VectorisedFloat(1.78), exhalationRate: VectorisedFloat(1.78)),
            "Heavy exercise": Activity(inhalationRate: VectorisedFloat(3.30), exhalationRate: VectorisedFloat(3.30)),
        ]
    }
}
