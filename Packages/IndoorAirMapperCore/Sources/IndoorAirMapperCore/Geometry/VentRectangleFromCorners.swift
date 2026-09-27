import Foundation
import simd

public enum VentRectangleConstants {
    public static let minimumSideMeters: Float = 0.05
    public static let maximumSideMeters: Float = 3
    /// A corner raycast farther than this from the vent's surface hit something else, for
    /// example a wall below a ceiling vent.
    public static let maximumOffPlaneMeters: Float = 0.03
    public static let maximumNormalDisagreementDegrees: Float = 15
}

public enum VentRectangleRejection: Error, Equatable, Sendable {
    case nonFinite
    /// `index` 0, 1, 2 for corners A, B, C.
    case cornerOffPlane(index: Int)
    case sideTooShort
    case sideTooLong
    case tiltedAgainstSurface

    public var message: String {
        switch self {
        case .nonFinite:
            return "The corners could not be measured. Start the size measurement again."
        case .cornerOffPlane(let index):
            return "Corner \(index + 1) is not on the vent's surface. Aim at it again."
        case .sideTooShort:
            return "The corners are too close together to measure the vent. Start the size measurement again."
        case .sideTooLong:
            return "The corners are too far apart for a vent. Start the size measurement again."
        case .tiltedAgainstSurface:
            return "The corners do not lie flat on the vent's surface. Start the size measurement again."
        }
    }

    /// The one corner to aim at again, keeping the others. Nil means start over.
    public var cornerToRepeat: Int? {
        if case .cornerOffPlane(let index) = self { return index }
        return nil
    }
}

public struct VentRectangle: Equatable, Sendable {
    public var center: SIMD3<Float>
    /// Rectangle in local XY, local X along edge AB, local Z the surface normal, positioned at `center`.
    public var transform: SpatialTransform
    public var widthMeters: Double
    public var heightMeters: Double
}

/// A vent's rectangle from three raycast corners (spec §38): A and B at the two ends of one
/// edge, C anywhere on the opposite edge. Unlike a two-corner diagonal, this measures the
/// direction of the vent's edges, so size and in-plane rotation are observations and do not
/// depend on the arbitrary world axes of the AR session.
public enum VentRectangleFromCorners {
    /// `planePoint` and `planeNormal` come from the raycast at the vent center. The normal
    /// points into the room and becomes local Z.
    public static func rectangle(
        a: SIMD3<Float>,
        b: SIMD3<Float>,
        c: SIMD3<Float>,
        planePoint: SIMD3<Float>,
        planeNormal: SIMD3<Float>
    ) -> Result<VentRectangle, VentRectangleRejection> {
        let inputs = [a, b, c, planePoint, planeNormal]
        guard inputs.allSatisfy(SpatialMath.isFinite), simd_length(planeNormal) > 1e-6 else { return .failure(.nonFinite) }
        let z = simd_normalize(planeNormal)
        let corners = [a, b, c]
        for (index, corner) in corners.enumerated() where abs(simd_dot(corner - planePoint, z)) > VentRectangleConstants.maximumOffPlaneMeters {
            return .failure(.cornerOffPlane(index: index))
        }
        let projected = corners.map { $0 - z * simd_dot($0 - planePoint, z) }
        let edge = projected[1] - projected[0]
        let width = simd_length(edge)
        guard width >= VentRectangleConstants.minimumSideMeters else { return .failure(.sideTooShort) }
        let x = edge / width
        let y = simd_cross(z, x)
        let signedHeight = simd_dot(projected[2] - projected[0], y)
        let height = abs(signedHeight)
        guard height >= VentRectangleConstants.minimumSideMeters else { return .failure(.sideTooShort) }
        guard width <= VentRectangleConstants.maximumSideMeters, height <= VentRectangleConstants.maximumSideMeters else {
            return .failure(.sideTooLong)
        }
        // The plane through the raw corners must agree with the surface that was hit.
        let spanned = simd_cross(b - a, c - a)
        guard simd_length(spanned) > 1e-9 else { return .failure(.sideTooShort) }
        let cosine = abs(simd_dot(simd_normalize(spanned), z))
        let limit = cos(VentRectangleConstants.maximumNormalDisagreementDegrees * .pi / 180)
        guard cosine >= limit else { return .failure(.tiltedAgainstSurface) }

        let center = (projected[0] + projected[1]) / 2 + y * (signedHeight / 2)
        let matrix = simd_float4x4(SIMD4<Float>(x, 0), SIMD4<Float>(y, 0), SIMD4<Float>(z, 0), SIMD4<Float>(center, 1))
        guard let transform = try? SpatialTransform(validating: matrix) else { return .failure(.nonFinite) }
        return .success(VentRectangle(center: center, transform: transform, widthMeters: Double(width), heightMeters: Double(height)))
    }
}
