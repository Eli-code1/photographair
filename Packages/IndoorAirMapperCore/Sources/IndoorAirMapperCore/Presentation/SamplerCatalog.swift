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
    public var isIntake: Bool
    public var dimensionsAreEstimated: Bool

    public init(
        name: String,
        shape: SamplerPartShape,
        position: SIMD3<Float>,
        rotationAxis: SIMD3<Float> = SIMD3(0, 1, 0),
        rotationRadians: Float = 0,
        colorHex: String,
        isIntake: Bool = false,
        dimensionsAreEstimated: Bool
    ) {
        self.name = name
        self.shape = shape
        self.position = position
        self.rotationAxis = rotationAxis
        self.rotationRadians = rotationRadians
        self.colorHex = colorHex
        self.isIntake = isIntake
        self.dimensionsAreEstimated = dimensionsAreEstimated
    }
}

public enum SamplerFactSource: String, CaseIterable, Sendable {
    case ownerMeasurement = "Owner's measurement"
    case manufacturer = "Manufacturer"
    case resellerListing = "Reseller listing"
    case estimate = "Estimate"
}

public struct SamplerFact: Equatable, Sendable {
    public var label: String
    public var value: String
    public var source: SamplerFactSource

    public init(label: String, value: String, source: SamplerFactSource) {
        self.label = label
        self.value = value
        self.source = source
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
    public var facts: [SamplerFact]
    public var aimHint: String
    public var intakeDescription: String
    public var placementDescription: String

    public init(
        kind: SamplerKind,
        displayName: String,
        parts: [SamplerPart],
        intakePoint: SIMD3<Float>,
        boundingSize: SIMD3<Float>,
        facts: [SamplerFact],
        aimHint: String,
        intakeDescription: String,
        placementDescription: String
    ) {
        self.kind = kind
        self.displayName = displayName
        self.parts = parts
        self.intakePoint = intakePoint
        self.boundingSize = boundingSize
        self.facts = facts
        self.aimHint = aimHint
        self.intakeDescription = intakeDescription
        self.placementDescription = placementDescription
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
    static let facingFrontAxis = SIMD3<Float>(1, 0, 0)
    static let facingFrontRadians = Float.pi / 2

    /// Centimeters with one decimal and "." as the separator, whatever the device locale.
    static func centimeters(_ meters: Float) -> String {
        String(format: "%.1f cm", locale: Locale(identifier: "en_US_POSIX"), Double(meters * 100))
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
