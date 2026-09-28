import Foundation
import simd

public enum SpatialTransformError: Error, Equatable {
    case invalidElementCount(Int)
    case nonFiniteElement(index: Int)
    /// A plane normal that is not finite or has no length, so it names no plane.
    case unusableNormal
}

/// A full 4x4 pose in ARKit world space, meters (spec §23, §146).
///
/// `matrix` holds 16 Floats in column-major order, the same order as the columns of
/// `simd_float4x4`: elements 0...3 are column 0, and elements 12...14 are the translation.
/// Every initializer validates its input, so an instance with a wrong element count or a
/// NaN or infinite element cannot exist, including one decoded from a hand-edited file (spec §138).
public struct SpatialTransform: Codable, Hashable, Sendable {
    public let matrix: [Float]

    public init(matrix: [Float]) throws {
        guard matrix.count == 16 else {
            throw SpatialTransformError.invalidElementCount(matrix.count)
        }
        if let index = matrix.firstIndex(where: { !$0.isFinite }) {
            throw SpatialTransformError.nonFiniteElement(index: index)
        }
        self.matrix = matrix
    }

    public init(validating simdMatrix: simd_float4x4) throws {
        let columns = [simdMatrix.columns.0, simdMatrix.columns.1, simdMatrix.columns.2, simdMatrix.columns.3]
        try self.init(matrix: columns.flatMap { [$0.x, $0.y, $0.z, $0.w] })
    }

    public init(translation: SIMD3<Float>) throws {
        var simdMatrix = matrix_identity_float4x4
        simdMatrix.columns.3 = SIMD4<Float>(translation, 1)
        try self.init(validating: simdMatrix)
    }

    /// Only for values already known to be 16 finite elements.
    private init(trustedMatrix: [Float]) {
        self.matrix = trustedMatrix
    }

    public static let identity = SpatialTransform(trustedMatrix: [
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
    ])

    public var simdMatrix: simd_float4x4 {
        simd_float4x4(
            SIMD4<Float>(matrix[0], matrix[1], matrix[2], matrix[3]),
            SIMD4<Float>(matrix[4], matrix[5], matrix[6], matrix[7]),
            SIMD4<Float>(matrix[8], matrix[9], matrix[10], matrix[11]),
            SIMD4<Float>(matrix[12], matrix[13], matrix[14], matrix[15])
        )
    }

    public var position: SIMD3<Float> {
        SIMD3<Float>(matrix[12], matrix[13], matrix[14])
    }

    public func settingPosition(_ position: SIMD3<Float>) throws -> SpatialTransform {
        var values = matrix
        values[12] = position.x
        values[13] = position.y
        values[14] = position.z
        return try SpatialTransform(matrix: values)
    }

    /// Spins the orientation about the world +Y (gravity up) axis while keeping the position fixed.
    /// ARKit world space is right handed with +Y up, so a positive angle turns +X toward -Z.
    /// If the angle or the result is not finite the transform is returned unchanged, because this
    /// method cannot throw and must never produce an invalid pose.
    public func rotatedAboutWorldY(radians: Float) -> SpatialTransform {
        guard radians.isFinite else {
            AppLog.ar.debug("Rotation about the vertical axis skipped: the angle is not a finite number")
            return self
        }
        let rotation = simd_float4x4(simd_quatf(angle: radians, axis: SIMD3<Float>(0, 1, 0)))
        var rotated = rotation * simdMatrix
        rotated.columns.3 = simdMatrix.columns.3
        guard let result = try? SpatialTransform(validating: rotated) else {
            AppLog.ar.debug("Rotation about the vertical axis skipped: the result is not a valid pose")
            return self
        }
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case matrix
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let values = try container.decode([Float].self, forKey: .matrix)
        do {
            try self.init(matrix: values)
        } catch {
            throw DecodingError.dataCorruptedError(
                forKey: .matrix,
                in: container,
                debugDescription: "A transform needs 16 finite numbers: \(error)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(matrix, forKey: .matrix)
    }
}
