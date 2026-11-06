import Foundation
import simd

/// Task b85: the tops of furniture as the review draws it, so a sampler put on a bed sits on the
/// mattress and not at the top of the bed's scanned box (which reaches the top of the headboard).
///
/// The parts come from `FurnitureDesigner.model(category:size:attributes:)`, the same call the
/// scene draws with, placed by the object's transform. A part's top counts when the part stands
/// upright and nothing drawn lies on that spot (the frame under a mattress, a cushion's base).
/// Sides are not in the way, as for the box tops before: a top behind a side is still found.
///
/// Built once per geometry (fix round 1), so a drag frame builds no furniture model: each object's
/// parts are prepared once, keyed by its ID and checked against its category, size and attributes.
/// An object that is not prepared, or has changed since, is prepared on the spot, and only when the
/// ray meets its box. `DrawnFurnitureTops()` prepares nothing and gives the same answers.
public struct DrawnFurnitureTops: Sendable {
    /// An object leaning more than about 45 degrees has no top (as `PlacementTargeting`).
    private static let objectUpCosine: Float = 0.7
    /// A part counts as upright only when it is drawn upright: turned about the vertical, if at all.
    private static let partUpCosine: Float = 0.999
    private static let parallelTolerance: Float = 1e-6
    private static let edgeTolerance: Float = 1e-4
    /// How far above a top another part must reach to cover it.
    private static let coverProbeMeters: Float = 0.005
    /// How far above a point the straight drop down to a top starts.
    private static let dropLiftMeters: Float = 0.001

    private let prepared: [UUID: Drawing]

    /// Nothing prepared: every object is prepared when a ray meets its box.
    public init() {
        prepared = [:]
    }

    /// `models` are designs already built for these objects (the review builds them once at load);
    /// an object without one gets its design built here.
    public init(objects: [RoomObject], models: [UUID: FurnitureModel] = [:]) {
        var prepared: [UUID: Drawing] = [:]
        for object in objects {
            prepared[object.id] = Drawing(object, model: models[object.id])
        }
        self.prepared = prepared
    }

    /// True when the object stands upright enough to have tops.
    public static func isUpright(_ object: RoomObject) -> Bool {
        upAxis(object.transform.simdMatrix) != nil
    }

    /// The first drawn top of `object` that the ray comes down onto, or nil when it meets none.
    /// `direction` should be of unit length, so `distance` is in meters.
    public func firstTop(of object: RoomObject, origin: SIMD3<Float>, direction: SIMD3<Float>) -> RoomModelHit? {
        let matrix = object.transform.simdMatrix
        guard SpatialMath.isFinite(origin), SpatialMath.isFinite(direction), let up = Self.upAxis(matrix) else { return nil }
        let inverse = matrix.inverse
        let o4 = inverse * SIMD4<Float>(origin, 1)
        let d4 = inverse * SIMD4<Float>(direction, 0)
        let o = SIMD3<Float>(o4.x, o4.y, o4.z)
        let d = SIMD3<Float>(d4.x, d4.y, d4.z)
        guard d.y < -Self.parallelTolerance, Self.rayMeetsBox(origin: o, direction: d, half: simd_abs(object.dimensions.simd) / 2) else { return nil }
        let parts = drawing(of: object).parts
        var best: (along: Float, local: SIMD3<Float>)?
        for part in parts {
            guard let topY = part.topY, o.y > topY else { continue }
            let along = (topY - o.y) / d.y
            guard along.isFinite, along > 0 else { continue }
            if let current = best, current.along <= along { continue }
            let local = o + d * along
            guard part.isOverTop(local), !Self.isCovered(local, by: parts) else { continue }
            best = (along, local)
        }
        guard let best else { return nil }
        let world = matrix * SIMD4<Float>(best.local, 1)
        let position = SIMD3<Float>(world.x, world.y, world.z)
        guard SpatialMath.isFinite(position) else { return nil }
        return RoomModelHit(position: position, normal: up, target: .object(category: object.category, id: object.id, face: .top), distance: simd_distance(origin, position))
    }

    /// The highest drawn top of `object` straight under `point` (along the object's up), not above it.
    /// `distance` is from `point`.
    public func topUnder(_ point: SIMD3<Float>, of object: RoomObject) -> RoomModelHit? {
        guard let up = Self.upAxis(object.transform.simdMatrix) else { return nil }
        guard var hit = firstTop(of: object, origin: point + up * Self.dropLiftMeters, direction: -up) else { return nil }
        hit.distance = simd_distance(point, hit.position)
        return hit
    }

    /// True when a drawn part of `object` holds `point`.
    public func isDrawn(at point: SIMD3<Float>, of object: RoomObject) -> Bool {
        let matrix = object.transform.simdMatrix
        guard SpatialMath.isFinite(point), abs(matrix.determinant) > 1e-9 else { return false }
        let local4 = matrix.inverse * SIMD4<Float>(point, 1)
        let local = SIMD3<Float>(local4.x, local4.y, local4.z)
        guard all(simd_abs(local) .<= simd_abs(object.dimensions.simd) / 2 + Self.edgeTolerance) else { return false }
        return drawing(of: object).parts.contains { $0.holds(local) }
    }

    /// The prepared drawing when it still matches the object, otherwise one prepared now.
    private func drawing(of object: RoomObject) -> Drawing {
        if let ready = prepared[object.id], ready.matches(object) { return ready }
        return Drawing(object, model: nil)
    }

    // MARK: Geometry

    private static func upAxis(_ matrix: simd_float4x4) -> SIMD3<Float>? {
        guard abs(matrix.determinant) > 1e-9 else { return nil }
        let column = SIMD3<Float>(matrix.columns.1.x, matrix.columns.1.y, matrix.columns.1.z)
        guard SpatialMath.isFinite(column), simd_length(column) > 1e-9 else { return nil }
        let up = simd_normalize(column)
        return up.y >= objectUpCosine ? up : nil
    }

    /// True when the ray, in the object's frame, meets its box ahead of the origin (or starts inside it).
    private static func rayMeetsBox(origin: SIMD3<Float>, direction: SIMD3<Float>, half: SIMD3<Float>) -> Bool {
        var entry: Float = 0
        var exit = Float.infinity
        for axis in 0..<3 {
            let extent = half[axis] + edgeTolerance
            if abs(direction[axis]) < 1e-9 {
                if abs(origin[axis]) > extent { return false }
                continue
            }
            let a = (-extent - origin[axis]) / direction[axis]
            let b = (extent - origin[axis]) / direction[axis]
            entry = max(entry, min(a, b))
            exit = min(exit, max(a, b))
        }
        return entry <= exit
    }

    /// True when a drawn part lies on the spot just above `point`, so a top there is hidden.
    private static func isCovered(_ point: SIMD3<Float>, by parts: [Part]) -> Bool {
        let probe = point + SIMD3<Float>(0, coverProbeMeters, 0)
        return parts.contains { $0.holds(probe) }
    }

    // MARK: Prepared parts

    private struct Drawing: Sendable {
        let category: String
        let size: SIMD3<Float>
        let attributes: [String]
        let parts: [Part]

        init(_ object: RoomObject, model: FurnitureModel?) {
            category = object.category
            size = object.dimensions.simd
            attributes = object.attributes ?? []
            let design = model ?? FurnitureDesigner.model(category: category, size: size, attributes: attributes)
            parts = design.parts.map(Part.init)
        }

        func matches(_ object: RoomObject) -> Bool {
            object.category == category && object.dimensions.simd == size && (object.attributes ?? []) == attributes
        }
    }

    private struct Part: Sendable {
        let position: SIMD3<Float>
        let inverseRotation: simd_quatf
        let half: SIMD3<Float>
        let isCylinder: Bool
        /// The height of the upper face in the object's frame; nil for a part not drawn upright.
        let topY: Float?

        init(_ part: FurniturePart) {
            position = part.position
            let axisLength = simd_length(part.rotationAxis)
            let rotation = part.rotationRadians.isFinite && axisLength > 1e-9
                ? simd_quatf(angle: part.rotationRadians, axis: part.rotationAxis / axisLength)
                : simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
            inverseRotation = rotation.inverse
            switch part.shape {
            case .box(let size, _):
                half = simd_abs(size) / 2
                isCylinder = false
            case .cylinder(let radius, let height):
                half = SIMD3(abs(radius), abs(height) / 2, abs(radius))
                isCylinder = true
            }
            let top = part.position.y + half.y
            topY = rotation.act(SIMD3<Float>(0, 1, 0)).y >= DrawnFurnitureTops.partUpCosine && top.isFinite ? top : nil
        }

        private func local(_ point: SIMD3<Float>) -> SIMD3<Float> {
            inverseRotation.act(point - position)
        }

        /// True when `point` (on the plane of the top) lies over the top.
        func isOverTop(_ point: SIMD3<Float>) -> Bool {
            let p = local(point)
            let tolerance = DrawnFurnitureTops.edgeTolerance
            if isCylinder {
                return p.x * p.x + p.z * p.z <= (half.x + tolerance) * (half.x + tolerance)
            }
            return abs(p.x) <= half.x + tolerance && abs(p.z) <= half.z + tolerance
        }

        /// True when `point`, in the object's frame, lies inside the part.
        func holds(_ point: SIMD3<Float>) -> Bool {
            let p = local(point)
            if isCylinder {
                return abs(p.y) < half.y && p.x * p.x + p.z * p.z < half.x * half.x
            }
            return abs(p.x) < half.x && abs(p.y) < half.y && abs(p.z) < half.z
        }
    }
}
