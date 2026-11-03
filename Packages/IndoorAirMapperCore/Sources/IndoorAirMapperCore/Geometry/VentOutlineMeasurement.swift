import Foundation
import simd

public enum VentOutlineConstants {
    /// The longer side of a vent (task 36: an outlet or a knob is smaller, blinds are bigger).
    public static let minimumLongerSideMeters: Float = 0.12
    public static let maximumLongerSideMeters: Float = 1.50
    /// Each corner lies within this distance of the plane through the other three.
    public static let maximumPlaneDeviationMeters: Float = 0.02
    /// The tapped point may lie this far outside the outline (the tap and the edges are both measured).
    public static let tapToleranceMeters: Float = 0.01
    /// How long the one-tap search looks for the outline. Task 47: 3 s, was 2. It still ends as
    /// soon as one outline was seen in 3 frames.
    public static let searchSeconds: TimeInterval = 3
    /// Task 47: Vision's smallest rectangle for the one-tap search, a share of the picture. A vent
    /// of 0.3 m in a ceiling of 2.7 m seen by a standing person takes about a tenth or less, so
    /// the 0.1 of before could refuse it.
    public static let searchMinimumSize: Float = 0.03
    /// Of all rectangles Vision reports, these many nearest to the middle are measured.
    public static let searchMaximumRectangles = 8
    /// How many Vision may report before the nearest are chosen. Vision keeps its own best when
    /// it has more, so this is larger than what is measured.
    public static let searchVisionObservations = 32
    /// Task 47: one slot of a slot diffuser is about 1.2 by 0.03 m, a ratio of 0.025, below the
    /// 0.1 of the detection during the scan. Only the one-tap search looks this thin.
    public static let searchMinimumAspectRatio: Float = 0.02
}

public enum VentOutlineRejection: Error, Equatable, Sendable {
    case notFinite, notInOnePlane, tooSmall, tooLarge, tapOutside
}

/// A vent's outline found around a tap: four corners on the surface, in the order top left, top
/// right, bottom right, bottom left of the picture, and the size they span.
public struct VentOutline: Equatable, Sendable {
    public var corners: [SIMD3<Float>]
    public var center: SIMD3<Float>
    /// Faces the side the camera was on.
    public var normal: SIMD3<Float>
    /// Local X along the top and bottom edges, local Z the normal, positioned at `center`.
    public var transform: SpatialTransform
    public var widthMeters: Double
    public var heightMeters: Double
}

/// Four corners found in the camera picture and put onto the surface become a measured vent size.
/// Only an outline that looks like a vent is offered: its longer side 0.12 to 1.50 m, its corners
/// in one plane within 2 cm, and the tapped point inside it.
public enum VentOutlineMeasurement {
    public static func measure(corners: [SIMD3<Float>], tap: SIMD3<Float>, cameraPosition: SIMD3<Float>) -> Result<VentOutline, VentOutlineRejection> {
        guard corners.count == 4, (corners + [tap, cameraPosition]).allSatisfy(SpatialMath.isFinite) else { return .failure(.notFinite) }
        guard planeDeviation(of: corners) <= VentOutlineConstants.maximumPlaneDeviationMeters else { return .failure(.notInOnePlane) }
        guard let observation = WorldRectangleEstimator.estimate(corners: corners, cameraPosition: cameraPosition, visionConfidence: 1, grilleScore: nil, timestamp: 0) else {
            return .failure(.notFinite)
        }
        let longer = max(observation.widthMeters, observation.heightMeters)
        guard longer >= VentOutlineConstants.minimumLongerSideMeters else { return .failure(.tooSmall) }
        guard longer <= VentOutlineConstants.maximumLongerSideMeters else { return .failure(.tooLarge) }

        let z = observation.normal
        guard let x = observation.widthDirection ?? InPlaneDirection.unit(corners[1] - corners[0], inPlaneWithNormal: z) else { return .failure(.notFinite) }
        let y = simd_cross(z, x)
        let center = observation.center
        let offset = tap - center
        let halfWidth = observation.widthMeters / 2 + VentOutlineConstants.tapToleranceMeters
        let halfHeight = observation.heightMeters / 2 + VentOutlineConstants.tapToleranceMeters
        guard abs(simd_dot(offset, x)) <= halfWidth, abs(simd_dot(offset, y)) <= halfHeight else { return .failure(.tapOutside) }

        let matrix = simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(center, 1))
        guard let transform = try? SpatialTransform(validating: matrix) else { return .failure(.notFinite) }
        return .success(VentOutline(
            corners: corners,
            center: center,
            normal: z,
            transform: transform,
            widthMeters: Double(observation.widthMeters),
            heightMeters: Double(observation.heightMeters)
        ))
    }

    /// A corner dragged to a point of the view: it moves on the outline's own plane, and the size
    /// is measured again with the same checks.
    public static func moving(_ outline: VentOutline, corner index: Int, toScreenPoint point: SIMD2<Float>, camera: ViewCamera, tap: SIMD3<Float>) -> Result<VentOutline, VentOutlineRejection> {
        guard outline.corners.indices.contains(index),
              let ray = camera.ray(through: point),
              let onPlane = RayPlane.intersection(origin: ray.origin, direction: ray.direction, planePoint: outline.center, planeNormal: outline.normal)
        else { return .failure(.notFinite) }
        var corners = outline.corners
        corners[index] = onPlane
        return measure(corners: corners, tap: tap, cameraPosition: camera.position)
    }

    /// A candidate's rectangle as four corners (top left, top right, bottom right, bottom left),
    /// along its measured width edge when it has one.
    /// Task 40: the rectangles of one camera frame, put onto the surface. Rectangles that lie in
    /// one line in one plane are joined the way the detection joins them (`HVACPartUnion`), so a
    /// long register seen as groups of slats gets its whole outline. The joined outlines that
    /// look like a vent around the tap, biggest first.
    /// Task 47: then the long ones that lie side by side are joined (`HVACSlotUnion`), so the two
    /// or three slots of a slot diffuser are one outline around all of them.
    public static func measureJoined(cornerSets: [[SIMD3<Float>]], tap: SIMD3<Float>, cameraPosition: SIMD3<Float>) -> [VentOutline] {
        let parts = cornerSets.compactMap { part(of: $0, cameraPosition: cameraPosition) }
        // In a row first, so a slot seen in pieces is one slot before it is set beside another.
        let rows = HVACPartUnion.groups(parts).map { HVACPartUnion.union(of: $0.map { parts[$0] }) }
        let joined = HVACSlotUnion.groups(rows).map { HVACSlotUnion.union(of: $0.map { rows[$0] }) }
        let outlines = joined.compactMap { union -> VentOutline? in
            let normal = simd_normalize(union.normal)
            let x = simd_normalize(union.longAxis)
            let y = simd_cross(normal, x)
            let w = union.longSide / 2, h = union.shortSide / 2
            let corners = [union.center - x * w + y * h, union.center + x * w + y * h, union.center + x * w - y * h, union.center - x * w - y * h]
            return try? measure(corners: corners, tap: tap, cameraPosition: cameraPosition).get()
        }
        return outlines.sorted { $0.widthMeters * $0.heightMeters > $1.widthMeters * $1.heightMeters }
    }

    /// One rectangle as a part, nil when its corners are not in one plane or give no direction.
    private static func part(of corners: [SIMD3<Float>], cameraPosition: SIMD3<Float>) -> HVACRectanglePart? {
        guard corners.count == 4, corners.allSatisfy(SpatialMath.isFinite),
              planeDeviation(of: corners) <= VentOutlineConstants.maximumPlaneDeviationMeters,
              let observation = WorldRectangleEstimator.estimate(corners: corners, cameraPosition: cameraPosition, visionConfidence: 1, grilleScore: nil, timestamp: 0),
              let widthAxis = observation.widthDirection ?? InPlaneDirection.unit(corners[1] - corners[0], inPlaneWithNormal: observation.normal)
        else { return nil }
        let widthIsLonger = observation.widthMeters >= observation.heightMeters
        return HVACRectanglePart(
            center: observation.center, normal: observation.normal,
            longAxis: widthIsLonger ? widthAxis : simd_normalize(simd_cross(observation.normal, widthAxis)),
            longSide: max(observation.widthMeters, observation.heightMeters), shortSide: min(observation.widthMeters, observation.heightMeters), weight: 1
        )
    }

    public static func corners(of candidate: HVACCandidate) -> [SIMD3<Float>] {
        let center = candidate.center.simd
        let normal = simd_normalize(candidate.normal.simd)
        guard SpatialMath.isFinite(center), SpatialMath.isFinite(normal) else { return [] }
        let x = candidate.widthDirection.flatMap { InPlaneDirection.unit($0.simd, inPlaneWithNormal: normal) }
            ?? (try? SpatialTransform.planeAligned(center: center, normal: normal)).map { transform -> SIMD3<Float> in
                let column = transform.simdMatrix.columns.0
                return SIMD3(column.x, column.y, column.z)
            }
        guard let x else { return [] }
        let y = simd_cross(normal, x)
        let w = candidate.widthMeters / 2, h = candidate.heightMeters / 2
        return [center - x * w + y * h, center + x * w + y * h, center + x * w - y * h, center - x * w - y * h]
    }

    /// The largest distance of a corner from the plane through the other three. Unlike the
    /// distance from a fitted plane, it does not shrink by spreading one lifted corner over four.
    static func planeDeviation(of corners: [SIMD3<Float>]) -> Float {
        var largest: Float = 0
        for index in 0..<4 {
            let others = (0..<4).filter { $0 != index }.map { corners[$0] }
            let normal = simd_cross(others[1] - others[0], others[2] - others[0])
            let length = simd_length(normal)
            guard length > 1e-9 else { return .infinity }
            largest = max(largest, abs(simd_dot(corners[index] - others[0], normal / length)))
        }
        return largest
    }
}

/// The texts of the one-tap size. Plain words, no technical terms.
public enum VentOutlineTexts {
    public static let findingHint = "Looking for the vent's edges. Hold the iPad still."
    public static let notFoundMessage = "The edges couldn't be found. Pick a size, or set it with the sliders."
    /// Task 47: over an outline the app offers when it found none.
    public static let offeredMessage = "The edges couldn't be found. Pull the corners out to the vent's edges."
    /// In the form, for the size of an offered outline taken with "Looks Right".
    public static let setByYouNote = "Set by you from the outline."
    public static let looksRightTitle = "Looks Right"
    public static let setSizeMyselfTitle = "Set Size Myself"
    public static let measureByCornersTitle = "Measure by Corners"
    public static let measuredNote = "Measured from the vent's edges."
    public static let dragHint = "Drag a corner if the outline is off."
    /// The Diagnostics switch for the outlines drawn over the scan.
    public static let scanOverlayToggle = "Show vent outlines during the scan"

    /// "31 × 7 cm", to the centimeter: the one spelling of a vent's size on screens (`VentSizeText`).
    public static func size(widthMeters: Double, heightMeters: Double) -> String {
        VentSizeText.onScreen(widthMeters: widthMeters, heightMeters: heightMeters)
    }
}
