import Foundation
import simd

/// The sampler models the app knows how to draw. Anything else is drawn with the generic marker.
/// The OOTA (task 105) is drawn, but its size, intake and support are provisional (docs/OOTA-SAMPLER.md).
public enum SamplerKind: String, CaseIterable, Sendable {
    case aerosolSense, apollo, oota, other
}

public enum SamplerPartShape: Equatable, Sendable {
    /// Centered on the part position.
    case box(size: SIMD3<Float>, cornerRadius: Float)
    /// Axis along local +Y before the part's rotation, like RealityKit's generated cylinders.
    case cylinder(radius: Float, height: Float)
    case sphere(radius: Float)
    /// A slab along Z whose outline seen from the front is a rounded rectangle (`cornerRadius`),
    /// with its front and back edges rounded by the smaller `edgeRadius`. Centered on the part.
    /// `frontHole` (x, y center and radius on the front face; radius 0 for none) leaves a round
    /// hole in the front face, so parts behind it show through. `backHole` does the same in the
    /// back face, its x and y in the same axes as the front's.
    case roundedPrism(size: SIMD3<Float>, cornerRadius: Float, edgeRadius: Float, frontHole: SIMD3<Float>, backHole: SIMD3<Float> = .zero)
    /// A shallow cone band facing +Z, centered on the part position: the outer edge sits at
    /// z = +depth/2 and the inner edge at z = -depth/2, so a face dishes inward toward a hole.
    case bevelRing(innerRadius: Float, outerRadius: Float, depth: Float)
    /// A one-piece fan grille in the local XY plane, facing +Z: a solid hub, `slatCount` thin
    /// slats that each curve by `sweepRadians` from hub to rim (clockwise seen from the front for
    /// a negative sweep), gaps as wide as the slats, and an outer rim band.
    case swirlGrille(hubRadius: Float, outerRadius: Float, slatCount: Int, sweepRadians: Float, thickness: Float)
}

public struct SamplerPart: Equatable, Sendable {
    public var name: String
    public var shape: SamplerPartShape
    /// Center of the part in meters, relative to the base center. +Y up, +Z toward the device front.
    public var position: SIMD3<Float>
    public var rotationAxis: SIMD3<Float>
    /// Identity when zero.
    public var rotationRadians: Float
    public var colorHex: String
    /// Physically based material values, 0...1.
    public var roughness: Float
    public var metallic: Float
    /// 1 is opaque. Below 1 the part is see-through.
    public var opacity: Float
    public var isIntake: Bool
    /// False only when the part's main size comes from a source. Corner and edge radii and cut-outs
    /// are always estimates, even on a part flagged false.
    public var dimensionsAreEstimated: Bool

    public init(
        name: String,
        shape: SamplerPartShape,
        position: SIMD3<Float>,
        rotationAxis: SIMD3<Float> = SIMD3(0, 1, 0),
        rotationRadians: Float = 0,
        colorHex: String,
        roughness: Float = 0.8,
        metallic: Float = 0,
        opacity: Float = 1,
        isIntake: Bool = false,
        dimensionsAreEstimated: Bool
    ) {
        self.name = name
        self.shape = shape
        self.position = position
        self.rotationAxis = rotationAxis
        self.rotationRadians = rotationRadians
        self.colorHex = colorHex
        self.roughness = roughness
        self.metallic = metallic
        self.opacity = opacity
        self.isIntake = isIntake
        self.dimensionsAreEstimated = dimensionsAreEstimated
    }
}

/// An illustration of a sampler model built from simple shapes. It never changes a stored
/// position or size: the annotation's anchor stays the stored transform (spec §24, §176).
public struct SamplerModelDescription: Equatable, Sendable {
    public var kind: SamplerKind
    public var displayName: String
    public var parts: [SamplerPart]
    /// Where room air first meets the device, relative to the base center. This is the
    /// scientifically meaningful point, so a marker attaches the model here.
    public var intakePoint: SIMD3<Float>
    /// Overall width, height, and depth of all parts together.
    public var boundingSize: SIMD3<Float>
    public var aimHint: String
    /// True for the drawing of a device on a tripod (an Apollo then has its tripod mount instead of
    /// its rubber feet). Each kind has at most one drawing of each.
    public var isOnTripod: Bool
    /// True while the device's assembled size and how it is supported are not confirmed (the OOTA,
    /// task 105; the open questions are in docs/OOTA-SAMPLER.md). Its intake part is known, but where its
    /// `intakePoint` sits follows the provisional size (for the OOTA the middle of the filter, the same
    /// point as in `SamplerMount.body`). A mark for the code and docs/OOTA-SAMPLER.md only: the owner wants
    /// users to see such a model like any other, so no screen and no export text says it.
    public var measurementsAreProvisional: Bool

    public init(
        kind: SamplerKind,
        displayName: String,
        parts: [SamplerPart],
        intakePoint: SIMD3<Float>,
        boundingSize: SIMD3<Float>,
        aimHint: String,
        isOnTripod: Bool = false,
        measurementsAreProvisional: Bool = false
    ) {
        self.kind = kind
        self.displayName = displayName
        self.parts = parts
        self.intakePoint = intakePoint
        self.boundingSize = boundingSize
        self.aimHint = aimHint
        self.isOnTripod = isOnTripod
        self.measurementsAreProvisional = measurementsAreProvisional
    }
}

public enum SamplerCatalog {
    public static let genericAimHint = "Aim at the sampler's air intake."

    /// Case-insensitive and ignores surrounding whitespace, because sampler types are typed by hand.
    public static func kind(forSamplerType type: String?) -> SamplerKind {
        guard let type else { return .other }
        switch type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "aerosolsense": return .aerosolSense
        case "apollo": return .apollo
        case "oota": return .oota
        default: return .other
        }
    }

    /// The drawing of a device resting on a surface.
    public static func description(for kind: SamplerKind) -> SamplerModelDescription? {
        description(for: kind, onTripod: false)
    }

    /// `onTripod`: the drawing of the device on a stand. Only the Apollo looks different there (on
    /// its tripod mount instead of its rubber feet); a type that can't go on a stand has one drawing.
    public static func description(for kind: SamplerKind, onTripod: Bool) -> SamplerModelDescription? {
        switch kind {
        case .apollo: return apollo(onTripod: onTripod)
        case .aerosolSense: return aerosolSense
        // One drawing: how an OOTA is supported is not known yet.
        case .oota: return oota
        case .other: return nil
        }
    }

    /// The drawing that goes with a plan: on its tripod when the plan draws a stand.
    public static func description(for plan: SamplerDrawingPlan, samplerType: String?) -> SamplerModelDescription? {
        description(for: kind(forSamplerType: samplerType), onTripod: plan.drawsStand)
    }

    public static func aimHint(forSamplerType type: String?) -> String {
        description(for: kind(forSamplerType: type))?.aimHint ?? genericAimHint
    }

    /// Rotation that turns a cylinder's +Y axis to face the device front (+Z).
    static let facingFront = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
    /// Rotation that turns a cylinder's +Y axis, or a flat part's +Z face, to face the device back.
    static let facingBackFromY = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
    static let facingBackFromZ = simd_quatf(angle: .pi, axis: SIMD3<Float>(0, 1, 0))

    /// A part's axis and angle from a quaternion, so composed rotations fit the part list.
    static func axisAngle(_ rotation: simd_quatf) -> (axis: SIMD3<Float>, radians: Float) {
        let angle = rotation.angle
        guard abs(angle) > 1e-6 else { return (SIMD3(0, 1, 0), 0) }
        return (simd_normalize(rotation.axis), angle)
    }

    /// Axis-aligned bounds of every part placed on the base center, after rotation.
    public static func boundingBox(of parts: [SamplerPart]) -> (min: SIMD3<Float>, max: SIMD3<Float>) {
        var low = SIMD3<Float>(repeating: .infinity)
        var high = SIMD3<Float>(repeating: -.infinity)
        for part in parts {
            let half = halfExtents(part.shape)
            let rotation = part.rotationRadians == 0
                ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
                : simd_quatf(angle: part.rotationRadians, axis: simd_normalize(part.rotationAxis))
            for corner in 0..<8 {
                let sign = SIMD3<Float>(corner & 1 == 0 ? -1 : 1, corner & 2 == 0 ? -1 : 1, corner & 4 == 0 ? -1 : 1)
                let point = part.position + rotation.act(sign * half)
                low = simd_min(low, point)
                high = simd_max(high, point)
            }
        }
        return (low, high)
    }

    static func halfExtents(_ shape: SamplerPartShape) -> SIMD3<Float> {
        switch shape {
        case let .box(size, _): return size / 2
        case let .cylinder(radius, height): return SIMD3(radius, height / 2, radius)
        case let .sphere(radius): return SIMD3(repeating: radius)
        case let .roundedPrism(size, _, _, _, _): return size / 2
        case let .bevelRing(_, outerRadius, depth): return SIMD3(outerRadius, outerRadius, depth / 2)
        case let .swirlGrille(_, outerRadius, _, _, thickness): return SIMD3(outerRadius, outerRadius, thickness / 2)
        }
    }

    static func part(
        _ name: String,
        _ shape: SamplerPartShape,
        at position: SIMD3<Float>,
        rotation: simd_quatf? = nil,
        color: String,
        roughness: Float = 0.8,
        metallic: Float = 0,
        opacity: Float = 1,
        isIntake: Bool = false,
        estimated: Bool = true
    ) -> SamplerPart {
        let (axis, radians) = rotation.map(axisAngle) ?? (SIMD3(0, 1, 0), 0)
        return SamplerPart(
            name: name, shape: shape, position: position, rotationAxis: axis, rotationRadians: radians,
            colorHex: color, roughness: roughness, metallic: metallic, opacity: opacity, isIntake: isIntake, dimensionsAreEstimated: estimated
        )
    }
}

public enum ColorHex {
    /// "#RRGGBB" to 0...1 components. Nil for anything else.
    public static func rgb(_ hex: String) -> SIMD3<Float>? {
        guard hex.count == 7, hex.first == "#" else { return nil }
        let digits = hex.dropFirst()
        guard digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        return SIMD3<Float>(
            Float((value >> 16) & 0xFF) / 255,
            Float((value >> 8) & 0xFF) / 255,
            Float(value & 0xFF) / 255
        )
    }
}
