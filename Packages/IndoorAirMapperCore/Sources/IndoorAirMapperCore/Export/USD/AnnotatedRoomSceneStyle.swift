import simd

// How the 3D file of a room looks: sizes that are choices for the drawing, the body of a
// sampler, and the colors. The colors are the ones of the 3D review in the app, so the file and
// the app show the same thing.
extension AnnotatedRoomSceneBuilder {
    /// Sizes that are choices for the drawing, not measurements. All in meters.
    enum Drawing {
        /// Doors, windows, and openings lie in the plane of their wall. Drawn this thick, they
        /// stand out on both sides of it instead of flickering in it. The 3D review of the app
        /// uses the same depth.
        static let panelThickness: Float = 0.05
        static let ventThickness: Float = 0.02
        /// A vent whose size was never recorded.
        static let standInVentSide: Float = 0.30
        static let samplerPositionRadius: Float = 0.025
        static let samplerPoleRadius: Float = 0.01
        /// For a sampler of a type the app has no model of.
        static let samplerMarkerRadius: Float = 0.06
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

    enum Materials {
        static let wall = USDMaterial(name: "Wall", color: SIMD3(0.80, 0.80, 0.80), opacity: Drawing.wallOpacity)
        static let floor = USDMaterial(name: "Floor", color: SIMD3(0.62, 0.62, 0.62))
        static let door = USDMaterial(name: "Door", color: SIMD3(0.55, 0.36, 0.20))
        static let window = USDMaterial(name: "Window", color: SIMD3(0.55, 0.80, 0.95), opacity: Drawing.windowOpacity)
        static let opening = USDMaterial(name: "Opening", color: SIMD3(0.35, 0.35, 0.35), opacity: Drawing.openingOpacity)
        static let furniture = USDMaterial(name: "Furniture", color: SIMD3(0.78, 0.68, 0.50), opacity: Drawing.furnitureOpacity)
        static let samplerMarker = USDMaterial(name: "SamplerMarker", color: SIMD3(0.95, 0.55, 0.10))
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
