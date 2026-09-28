import Foundation
import simd

/// The box the 3D review camera frames. Only the camera uses it: markers are always drawn at their
/// stored positions, never moved to fit this box (spec §176).
public enum ReviewSceneBounds {
    /// A single sampler has a zero-size box, which would put the camera at its minimum distance;
    /// this keeps at least a couple of meters in view around it.
    public static let minimumHalfExtentMeters: Float = 1.0

    /// Room geometry bounds when there are surfaces, otherwise the bounding box of every annotation.
    /// Nil when there is nothing to show at all.
    public static func bounds(geometry: RoomGeometry?, annotations: RoomAnnotations) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        if let geometry, let minBound = geometry.boundsMin, let maxBound = geometry.boundsMax {
            return padded(min: minBound, max: maxBound)
        }
        let points = annotationPoints(annotations)
        guard let first = points.first else { return nil }
        let minBound = points.reduce(first) { simd_min($0, $1) }
        let maxBound = points.reduce(first) { simd_max($0, $1) }
        return padded(min: minBound, max: maxBound)
    }

    /// What the framed camera fits into the view: every corner of the room's surfaces, and every
    /// annotation (one may lie outside the walls). A turned room then fills the view, not its box.
    public static func framingPoints(geometry: RoomGeometry?, annotations: RoomAnnotations) -> [SIMD3<Float>] {
        (geometry?.surfaces.flatMap(\.worldCorners) ?? []) + annotationPoints(annotations)
    }

    private static func annotationPoints(_ annotations: RoomAnnotations) -> [SIMD3<Float>] {
        annotations.samplers.map(\.transform.position)
            + annotations.hvac.map(\.transform.position)
            + annotations.referencePoints.map(\.transform.position)
            + annotations.measurements.flatMap { [$0.pointA.simd, $0.pointB.simd] }
    }

    private static func padded(min minBound: SIMD3<Float>, max maxBound: SIMD3<Float>) -> (min: SIMD3<Float>, max: SIMD3<Float>) {
        let center = (minBound + maxBound) / 2
        let half = simd_max((maxBound - minBound) / 2, SIMD3<Float>(repeating: minimumHalfExtentMeters))
        return (center - half, center + half)
    }
}
