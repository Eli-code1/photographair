import simd

// How the 3D file of a room looks: sizes that are choices for the drawing, the body of a
// sampler, and the colors. The colors are the ones of the 3D review in the app, so the file and
// the app show the same thing.
extension AnnotatedRoomSceneBuilder {
    /// Sizes that are choices for the drawing, not measurements. All in meters.
    enum Drawing {
        /// Doors, windows, and openings lie in the plane of their wall. Drawn this thick, they
        /// stand out on both sides of it instead of flickering in it.
        static let panelThickness: Float = 0.04
        static let ventThickness: Float = 0.02
        /// A vent whose size was never recorded.
        static let standInVentSide: Float = 0.30
        static let samplerPositionRadius: Float = 0.025
        static let samplerPoleRadius: Float = 0.01
        /// A position this far under a surface still counts as lying on it. Positions found by
        /// aiming lie up to 4 cm under the table top they were aimed at (field data).
        static let onSurfaceToleranceMeters: Float = 0.10
        /// Not solid, so the recorded position can be seen when it lies inside the body.
        static let samplerBodyOpacity: Float = 0.75
        /// A sampler whose body ends less than this above what is under it stands on it.
        static let smallestSamplerPoleMeters: Float = 0.05
        static let referencePointRadius: Float = 0.03
        static let measurementRadius: Float = 0.005
        static let measurementEndRadius: Float = 0.012
        static let wallOpacity: Float = 0.35
        static let windowOpacity: Float = 0.45
        static let openingOpacity: Float = 0.15
        static let furnitureOpacity: Float = 0.9
        /// Below this a size or a distance is treated as none.
        static let smallestSize: Float = 1e-4
    }

    /// The body of a sampler as a box, from the outer size of the device.
    enum SamplerBody {
        static let apollo = SIMD3<Float>(0.1105, 0.119, 0.0635)
        static let aerosolSense = SIMD3<Float>(0.356, 0.368, 0.330)
        static let other = SIMD3<Float>(0.12, 0.12, 0.12)

        /// By the name of the type, whatever its case. Any type that is not known gets the
        /// stand-in size.
        static func size(forType type: String?) -> SIMD3<Float> {
            let name = (type ?? "").lowercased()
            if name.contains("apollo") { return apollo }
            if name.contains("aerosolsense") || name.contains("aerosol sense") { return aerosolSense }
            return other
        }

        /// The recorded position is where the sampler takes in air, which is at the top of the
        /// device. So the box hangs below the position, with its top face centered on it.
        static func shape(forType type: String?) -> USDShape {
            shape(forType: type, undersideBelowPosition: size(forType: type).y)
        }

        /// The box with its underside `undersideBelowPosition` meters below the recorded
        /// position. A negative value puts the whole box above the position.
        static func shape(forType type: String?, undersideBelowPosition: Float) -> USDShape {
            let size = size(forType: type)
            return .box(size: size, center: SIMD3(0, size.y / 2 - undersideBelowPosition, 0))
        }
    }

    enum Materials {
        static let wall = USDMaterial(name: "Wall", color: SIMD3(0.80, 0.80, 0.80), opacity: Drawing.wallOpacity)
        static let floor = USDMaterial(name: "Floor", color: SIMD3(0.62, 0.62, 0.62))
        static let door = USDMaterial(name: "Door", color: SIMD3(0.55, 0.36, 0.20))
        static let window = USDMaterial(name: "Window", color: SIMD3(0.55, 0.80, 0.95), opacity: Drawing.windowOpacity)
        static let opening = USDMaterial(name: "Opening", color: SIMD3(0.35, 0.35, 0.35), opacity: Drawing.openingOpacity)
        static let furniture = USDMaterial(name: "Furniture", color: SIMD3(0.78, 0.68, 0.50), opacity: Drawing.furnitureOpacity)
        static let samplerBody = USDMaterial(name: "SamplerBody", color: SIMD3(0.95, 0.55, 0.10), opacity: Drawing.samplerBodyOpacity)
        static let samplerPosition = USDMaterial(name: "SamplerPosition", color: SIMD3(0.85, 0.10, 0.10))
        static let samplerPole = USDMaterial(name: "SamplerPole", color: SIMD3(0.25, 0.25, 0.27))
        static let supply = USDMaterial(name: "SupplyVent", color: SIMD3(0.15, 0.45, 0.95))
        static let returnAir = USDMaterial(name: "ReturnVent", color: SIMD3(0.85, 0.20, 0.25))
        static let exhaust = USDMaterial(name: "ExhaustVent", color: SIMD3(0.55, 0.30, 0.80))
        static let unknownVent = USDMaterial(name: "UnknownVent", color: SIMD3(0.45, 0.45, 0.45))
        static let measurement = USDMaterial(name: "Measurement", color: SIMD3(0.95, 0.85, 0.10))
        static let referencePoint = USDMaterial(name: "ReferencePoint", color: SIMD3(0.10, 0.65, 0.35))

        static func vent(_ type: HVACType) -> USDMaterial {
            switch type {
            case .supply: return supply
            case .returnAir: return returnAir
            case .exhaust: return exhaust
            case .unknown: return unknownVent
            }
        }
    }
}
