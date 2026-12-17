import Foundation
import simd

/// A wall drawn on the side dial, so the person picks a side by what they see in the room.
public struct VentDialLandmark: Equatable, Sendable {
    public var label: String
    /// Unit direction on the dial: x to the right, y to the top.
    public var dialPoint: SIMD2<Float>
    public var distanceMeters: Float
}

public enum VentDialLandmarks {
    /// The walls nearest to a ceiling or floor vent, nearest first, labeled by what is in them.
    /// Empty for a wall vent and without a room model.
    public static func landmarks(ventPosition: SIMD3<Float>, frame: VentDirectionFrame, geometry: RoomGeometry?) -> [VentDialLandmark] {
        guard frame.surface != .wall, let geometry, SpatialMath.isFinite(ventPosition) else { return [] }
        let children = Dictionary(grouping: geometry.surfaces.filter { $0.parentID != nil }, by: { $0.parentID })
        let found = geometry.surfaces.filter { $0.kind == .wall }.compactMap { wall -> VentDialLandmark? in
            let closest = closestPoint(on: wall, to: ventPosition)
            let offset = closest - ventPosition
            let flat = SIMD3<Float>(offset.x, 0, offset.z)
            let point = frame.dialPoint(of: flat)
            let length = simd_length(point)
            guard length > 1e-4, point.x.isFinite, point.y.isFinite else { return nil }
            let kinds = Set((children[wall.id] ?? []).map(\.kind))
            return VentDialLandmark(label: label(hasDoor: kinds.contains(.door), hasWindow: kinds.contains(.window)), dialPoint: point / length, distanceMeters: simd_length(flat))
        }
        return Array(found.sorted { $0.distanceMeters < $1.distanceMeters }.prefix(VentDirectionConstants.maximumLandmarks))
    }

    /// "Right, door wall" when a wall lies toward that position, otherwise "Right". What
    /// VoiceOver says for a dial position.
    public static func name(of position: VentDialPosition, landmarks: [VentDialLandmark]) -> String {
        let target = position.dialPoint
        // Within half the angle between two positions, so each wall names one position.
        let nearest = landmarks.first { simd_dot($0.dialPoint, target) >= cos(Float.pi / 8) }
        guard let nearest else { return position.title }
        return "\(position.title), \(nearest.label.lowercased())"
    }

    static func label(hasDoor: Bool, hasWindow: Bool) -> String {
        switch (hasDoor, hasWindow) {
        case (true, true): return "Door and window wall"
        case (true, false): return "Door wall"
        case (false, true): return "Window wall"
        case (false, false): return "Wall"
        }
    }

    /// The point of the wall rectangle (local XY of its transform, centered) nearest to `point`.
    private static func closestPoint(on wall: RoomSurface, to point: SIMD3<Float>) -> SIMD3<Float> {
        let matrix = wall.transform.simdMatrix
        let local = matrix.inverse * SIMD4<Float>(point, 1)
        let half = SIMD2<Float>(wall.dimensions.x, wall.dimensions.y) / 2
        let clamped = SIMD4<Float>(min(max(local.x, -half.x), half.x), min(max(local.y, -half.y), half.y), 0, 1)
        let world = matrix * clamped
        return SIMD3(world.x, world.y, world.z)
    }
}
