import Foundation
import simd

/// The sampler models the app knows how to draw. Anything else is drawn with the generic marker.
public enum SamplerKind: String, CaseIterable, Sendable {
    case aerosolSense, apollo, other
}

public enum SamplerPartShape: Equatable, Sendable {
    /// Centered on the part position.
    case box(size: SIMD3<Float>, cornerRadius: Float)
    /// Axis along local +Y before the part's rotation, like RealityKit's generated cylinders.
    case cylinder(radius: Float, height: Float)
    case sphere(radius: Float)
    /// A flat annulus in the local XY plane, facing +Z, centered on the part position.
    case ring(innerRadius: Float, outerRadius: Float, thickness: Float)
    /// A flat open frame in the local XY plane, facing +Z: straight sides and top, a half-round
    /// bottom, and a band `border` wide. Centered on the part position.
    case paddle(width: Float, height: Float, thickness: Float, border: Float)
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
    public var isIntake: Bool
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

    public init(
        kind: SamplerKind,
        displayName: String,
        parts: [SamplerPart],
        intakePoint: SIMD3<Float>,
        boundingSize: SIMD3<Float>,
        aimHint: String
    ) {
        self.kind = kind
        self.displayName = displayName
        self.parts = parts
        self.intakePoint = intakePoint
        self.boundingSize = boundingSize
        self.aimHint = aimHint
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
        default: return .other
        }
    }

    public static func description(for kind: SamplerKind) -> SamplerModelDescription? {
        switch kind {
        case .apollo: return apollo
        case .aerosolSense: return aerosolSense
        case .other: return nil
        }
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
        case let .ring(_, outerRadius, thickness): return SIMD3(outerRadius, outerRadius, thickness / 2)
        case let .paddle(width, height, thickness, _): return SIMD3(width / 2, height / 2, thickness / 2)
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
        isIntake: Bool = false,
        estimated: Bool = true
    ) -> SamplerPart {
        let (axis, radians) = rotation.map(axisAngle) ?? (SIMD3(0, 1, 0), 0)
        return SamplerPart(
            name: name, shape: shape, position: position, rotationAxis: axis, rotationRadians: radians,
            colorHex: color, roughness: roughness, metallic: metallic, isIntake: isIntake, dimensionsAreEstimated: estimated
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
