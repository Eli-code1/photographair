import Foundation
import simd

/// Where the camera of "Show in Room" stands for a candidate (Task 18 fix round 1): always inside
/// the room, looking at the candidate's face, far enough back to also see some of the room around it.
///
/// - Ceiling candidate: below it, looking up `ceilingLookUpRadians` from the horizontal, standing
///   toward the middle of the room so a wall edge beyond the candidate is in view.
/// - Wall candidate: in front of it, `wallOffNormalRadians` to the side of its normal, the side
///   toward the middle of the room first.
/// - Floor or table candidate: above it, looking down `floorLookDownRadians`.
/// - Anything else: along its normal.
///
/// The camera must stay inside the walls' outline, at least `wallClearanceMeters` from every wall,
/// and between floor and ceiling. Besides the candidate's face, at least one wall edge (a wall
/// against the ceiling or against another wall) must be in view, so the picture shows WHERE in
/// the room the candidate is, and the candidate must still cover `minimumViewHeightFraction` of
/// the view's height. To get there the camera moves back along its line of sight, then looks up
/// (or down) less, then tries other directions around the candidate. Only if no pose meets all of
/// that is the first pose inside the room used, coming closer as before.
public enum HVACCandidateCameraPose {
    public static let wallClearanceMeters: Float = 0.3
    public static let floorCeilingClearanceMeters: Float = 0.1
    public static let ceilingLookUpRadians: Float = 42 * .pi / 180
    public static let wallOffNormalRadians: Float = 27 * .pi / 180
    public static let floorLookDownRadians: Float = 55 * .pi / 180
    /// Ceiling and floor candidates: back far enough for a wall edge or corner to be in view.
    public static let minimumContextDistanceMeters: Float = 2.0
    public static let minimumWallDistanceMeters: Float = 1.5
    public static let minimumDistanceMeters: Float = 0.6
    /// Meters of the room seen across the smaller side of the view at the candidate, so the view
    /// shows where the candidate is (owner's pictures: closer showed mostly white wall).
    public static let contextWidthMeters: Float = 3.0
    /// The candidate's longer side takes at most this fraction of the shorter viewport axis.
    public static let fillFraction: Float = 0.35

    /// The candidate covers at least this fraction of the view's height.
    public static let minimumViewHeightFraction: Float = 0.1
    /// How far back the camera may move to bring a wall edge into view.
    public static let maximumDistanceMeters: Float = 8
    /// Smaller look-up angles tried for a ceiling candidate, largest first (all within 35 to 50 degrees).
    public static let ceilingLookUpAlternatives: [Float] = [42, 38, 35].map { $0 * .pi / 180 }
    public static let floorLookDownAlternatives: [Float] = [55, 45, 38].map { $0 * .pi / 180 }
    /// A wall edge counts as in view when a point of it projects inside this part of the view.
    private static let edgeViewFraction: Float = 0.95
    private static let contextDistanceStep: Float = 0.1

    private static let distanceStep: Float = 0.05
    private static let azimuthStep: Float = 15 * .pi / 180

    private enum Facing {
        case ceiling, floor, wall, other
    }

    /// The distance at which `contextWidthMeters` fill the smaller side of the view.
    static func contextDistance(viewportAspect: Float, verticalFOVRadians: Float) -> Float {
        let aspect = viewportAspect.isFinite && viewportAspect > 0 ? viewportAspect : 1
        let fov = verticalFOVRadians.isFinite && verticalFOVRadians > 0 && verticalFOVRadians < .pi ? verticalFOVRadians : 50 * .pi / 180
        return contextWidthMeters / 2 / (tan(fov / 2) * min(1, aspect))
    }

    public static func camera(for candidate: HVACCandidate, room: RoomGeometry?, viewportAspect: Float, verticalFOVRadians: Float) -> OrbitCamera {
        let center = candidate.center.simd
        let length = simd_length(candidate.normal.simd)
        let normal = length.isFinite && length > 1e-4 ? candidate.normal.simd / length : SIMD3<Float>(0, 0, 1)
        let outline = room.flatMap(RoomOutline.init(geometry:))
        let facing: Facing = normal.y < -0.8 ? .ceiling : normal.y > 0.8 ? .floor : abs(normal.y) < 0.3 ? .wall : .other

        let fit = fitDistance(candidate, viewportAspect: viewportAspect, verticalFOVRadians: verticalFOVRadians)
        let context = contextDistance(viewportAspect: viewportAspect, verticalFOVRadians: verticalFOVRadians)
        let preferredDistance: Float
        switch facing {
        case .ceiling, .floor: preferredDistance = max(fit, minimumContextDistanceMeters, context)
        case .wall, .other: preferredDistance = max(fit, minimumWallDistanceMeters, context)
        }

        let towardMiddle: Float? = outline.flatMap { outline in
            let offset = outline.middle - SIMD2(center.x, center.z)
            return simd_length(offset) > 1e-3 ? atan2(offset.x, offset.y) : nil
        }
        let options = poseOptions(facing: facing, normal: normal, towardMiddle: towardMiddle)
        if let outline, let room {
            let edges = wallEdges(of: room)
            let context = ViewCheck(candidate: candidate, edges: edges, aspect: viewportAspect, fov: verticalFOVRadians)
            for option in options {
                for elevation in elevationAlternatives(facing: facing, first: option.elevation) {
                    for distance in contextDistances(preferred: preferredDistance) {
                        let camera = orbitCamera(center: center, distance: distance, option: (option.azimuth, elevation))
                        if outline.allows(camera.position), context.isSatisfied(by: camera) { return camera }
                    }
                }
            }
        }
        for option in options {
            var distance = preferredDistance
            while distance >= minimumDistanceMeters - 1e-4 {
                let camera = orbitCamera(center: center, distance: distance, option: option)
                if outline?.allows(camera.position) ?? true { return camera }
                distance -= distanceStep
            }
        }
        // Nothing fits (a room smaller than the clearances): the closest preferred pose.
        return orbitCamera(center: center, distance: minimumDistanceMeters, option: options[0])
    }

    /// Preferred first, then farther back (moving back along the line of sight), then closer.
    private static func contextDistances(preferred: Float) -> [Float] {
        var result: [Float] = []
        var distance = preferred
        while distance <= maximumDistanceMeters + 1e-4 {
            result.append(distance)
            distance += contextDistanceStep
        }
        distance = preferred - contextDistanceStep
        while distance >= minimumDistanceMeters - 1e-4 {
            result.append(distance)
            distance -= contextDistanceStep
        }
        return result
    }

    private static func elevationAlternatives(facing: Facing, first: Float) -> [Float] {
        switch facing {
        case .ceiling: return ceilingLookUpAlternatives.map { -$0 }
        case .floor: return floorLookDownAlternatives
        case .wall, .other: return [first]
        }
    }

    /// Edges of every wall except its bottom edge: the top edge (where it meets the ceiling) and
    /// the two side edges (where it meets the next wall). World coordinates.
    public static func wallEdges(of room: RoomGeometry) -> [(SIMD3<Float>, SIMD3<Float>)] {
        room.surfaces.filter { $0.kind == .wall }.flatMap { surface -> [(SIMD3<Float>, SIMD3<Float>)] in
            let corners = surface.worldCorners
            guard corners.count == 4, corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return [] }
            let edges = (0..<4).map { (corners[$0], corners[($0 + 1) % 4]) }
            guard let bottom = edges.indices.min(by: { edges[$0].0.y + edges[$0].1.y < edges[$1].0.y + edges[$1].1.y }) else { return [] }
            return edges.indices.filter { $0 != bottom }.map { edges[$0] }
        }
    }

    /// Height of the candidate on screen as a fraction of the view's height (0 when behind the camera).
    public static func viewHeightFraction(of candidate: HVACCandidate, camera: OrbitCamera, viewportAspect: Float, verticalFOVRadians: Float) -> Float {
        let projection = Projection(camera: camera, aspect: viewportAspect, fov: verticalFOVRadians)
        let points = candidateCorners(candidate).compactMap(projection.project)
        guard points.count == 4, let low = points.map(\.y).min(), let high = points.map(\.y).max() else { return 0 }
        return (high - low) / 2
    }

    static func candidateCorners(_ candidate: HVACCandidate) -> [SIMD3<Float>] {
        guard let transform = try? SpatialTransform.planeAligned(center: candidate.center.simd, normal: candidate.normal.simd) else { return [] }
        let w = candidate.widthMeters / 2, h = candidate.heightMeters / 2
        let matrix = transform.simdMatrix
        return [SIMD3<Float>(-w, -h, 0), SIMD3(w, -h, 0), SIMD3(w, h, 0), SIMD3(-w, h, 0)].map { local in
            let world = matrix * SIMD4<Float>(local, 1)
            return SIMD3(world.x, world.y, world.z)
        }
    }

    /// The same pinhole projection as `ReviewCameraFraming.project`, with the camera matrix
    /// inverted once instead of once per point (the pose search projects many points).
    struct Projection {
        let view: simd_float4x4
        let tanHalf: Float
        let aspect: Float

        init(camera: OrbitCamera, aspect: Float, fov: Float) {
            view = camera.transformMatrix.inverse
            let validFOV = fov.isFinite && fov > 0.01 ? fov : 50 * .pi / 180
            tanHalf = tan(validFOV / 2)
            self.aspect = aspect.isFinite && aspect > 0.01 ? aspect : 1
        }

        func project(_ point: SIMD3<Float>) -> SIMD2<Float>? {
            let local = view * SIMD4<Float>(point, 1)
            let depth = -local.z
            guard depth > 0.01 else { return nil }
            return SIMD2(local.x / depth / (tanHalf * aspect), local.y / depth / tanHalf)
        }
    }

    /// Face fully in view, big enough, and a wall edge in view.
    private struct ViewCheck {
        let corners: [SIMD3<Float>]
        let edgeSamples: [SIMD3<Float>]
        let aspect: Float
        let fov: Float

        init(candidate: HVACCandidate, edges: [(SIMD3<Float>, SIMD3<Float>)], aspect: Float, fov: Float) {
            corners = HVACCandidateCameraPose.candidateCorners(candidate)
            edgeSamples = edges.flatMap { edge in (0...8).map { edge.0 + (edge.1 - edge.0) * Float($0) / 8 } }
            self.aspect = aspect
            self.fov = fov
        }

        func isSatisfied(by camera: OrbitCamera) -> Bool {
            let projection = Projection(camera: camera, aspect: aspect, fov: fov)
            let face = corners.compactMap(projection.project)
            guard face.count == 4, face.allSatisfy({ abs($0.x) <= 1 && abs($0.y) <= 1 }) else { return false }
            guard let low = face.map(\.y).min(), let high = face.map(\.y).max(),
                  (high - low) / 2 >= HVACCandidateCameraPose.minimumViewHeightFraction else { return false }
            let limit = HVACCandidateCameraPose.edgeViewFraction
            return edgeSamples.contains { sample in
                guard let point = projection.project(sample) else { return false }
                return abs(point.x) <= limit && abs(point.y) <= limit
            }
        }
    }

    private static func orbitCamera(center: SIMD3<Float>, distance: Float, option: (azimuth: Float, elevation: Float)) -> OrbitCamera {
        let range = OrbitCamera.fullElevationRangeRadians
        return OrbitCamera(
            target: center,
            distance: min(60, distance),
            azimuthRadians: option.azimuth,
            elevationRadians: min(max(option.elevation, range.lowerBound), range.upperBound),
            elevationRangeRadians: range
        )
    }

    /// Azimuth and elevation of the camera as seen from the candidate, best first.
    private static func poseOptions(facing: Facing, normal: SIMD3<Float>, towardMiddle: Float?) -> [(azimuth: Float, elevation: Float)] {
        switch facing {
        case .ceiling, .floor:
            let elevation = facing == .ceiling ? -ceilingLookUpRadians : floorLookDownRadians
            let first = towardMiddle ?? .pi / 4
            // Keeps the elevation, turns around the candidate: first, then 15, -15, 30, -30 ... degrees.
            var options = [(first, elevation)]
            for step in 1...12 {
                options.append((first + Float(step) * azimuthStep, elevation))
                options.append((first - Float(step) * azimuthStep, elevation))
            }
            return options
        case .wall:
            let normalAzimuth = atan2(normal.x, normal.z)
            let elevation = asin(max(-1, min(1, normal.y)))
            var sides = [normalAzimuth + wallOffNormalRadians, normalAzimuth - wallOffNormalRadians]
            if let towardMiddle, angleBetween(sides[1], towardMiddle) < angleBetween(sides[0], towardMiddle) {
                sides.reverse()
            }
            return sides.map { ($0, elevation) }
        case .other:
            return [(atan2(normal.x, normal.z), asin(max(-1, min(1, normal.y))))]
        }
    }

    private static func angleBetween(_ a: Float, _ b: Float) -> Float {
        let difference = remainder(a - b, 2 * .pi)
        return abs(difference)
    }

    private static func fitDistance(_ candidate: HVACCandidate, viewportAspect: Float, verticalFOVRadians: Float) -> Float {
        let fov = verticalFOVRadians.isFinite && verticalFOVRadians > 0.01 ? verticalFOVRadians : 50 * .pi / 180
        let aspect = viewportAspect.isFinite && viewportAspect > 0.01 ? viewportAspect : 1
        let tanHalf = tan(fov / 2) * min(1, aspect)
        let side = max(candidate.widthMeters, candidate.heightMeters)
        return side.isFinite ? side / 2 / (tanHalf * fillFraction) : 0
    }
}

/// The room seen from above: the convex outline of its walls, the walls themselves, and the
/// floor and ceiling heights. Follows the walls, not the world axes (RoomPlan rooms are often turned).
/// A room that is not convex (an L shape) is treated as its convex outline; the wall clearance
/// still keeps the camera away from every wall, including the inner corner.
struct RoomOutline {
    let walls: [(SIMD2<Float>, SIMD2<Float>)]
    let hull: [SIMD2<Float>]
    private let floorY: Float?
    private let ceilingY: Float?
    let middle: SIMD2<Float>

    init?(geometry: RoomGeometry) {
        let wallSurfaces = geometry.surfaces.filter { $0.kind == .wall }
        let segments: [(SIMD2<Float>, SIMD2<Float>)] = wallSurfaces.compactMap { surface in
            let bottom = surface.worldCorners.sorted { $0.y < $1.y }.prefix(2)
            guard bottom.count == 2, bottom.allSatisfy({ $0.x.isFinite && $0.z.isFinite }) else { return nil }
            let points = Array(bottom)
            return (SIMD2(points[0].x, points[0].z), SIMD2(points[1].x, points[1].z))
        }
        let hull = Self.convexHull(segments.flatMap { [$0.0, $0.1] })
        guard hull.count >= 3 else { return nil }
        walls = segments
        self.hull = hull
        floorY = geometry.floorY
        ceilingY = geometry.ceilingY
        middle = hull.reduce(SIMD2<Float>.zero, +) / Float(hull.count)
    }

    func allows(_ position: SIMD3<Float>) -> Bool {
        guard position.x.isFinite, position.y.isFinite, position.z.isFinite else { return false }
        let clearance = HVACCandidateCameraPose.wallClearanceMeters
        let vertical = HVACCandidateCameraPose.floorCeilingClearanceMeters
        if let floorY, position.y < floorY + vertical { return false }
        if let ceilingY, position.y > ceilingY - vertical { return false }
        let point = SIMD2(position.x, position.z)
        // Inside the counter-clockwise hull and at least the clearance from each of its edges.
        for index in hull.indices {
            let a = hull[index]
            let b = hull[(index + 1) % hull.count]
            let edge = b - a
            let cross = edge.x * (point.y - a.y) - edge.y * (point.x - a.x)
            guard cross >= 0 else { return false }
            if Self.distance(point, a, b) < clearance { return false }
        }
        return walls.allSatisfy { Self.distance(point, $0.0, $0.1) >= clearance }
    }

    private static func distance(_ point: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let edge = b - a
        let lengthSquared = simd_length_squared(edge)
        guard lengthSquared > 1e-8 else { return simd_distance(point, a) }
        let t = max(0, min(1, simd_dot(point - a, edge) / lengthSquared))
        return simd_distance(point, a + edge * t)
    }

    /// Andrew's monotone chain, counter-clockwise.
    private static func convexHull(_ points: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let sorted = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count >= 3 else { return sorted }
        func cross(_ o: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lower: [SIMD2<Float>] = []
        for point in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], point) <= 1e-6 { lower.removeLast() }
            lower.append(point)
        }
        var upper: [SIMD2<Float>] = []
        for point in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], point) <= 1e-6 { upper.removeLast() }
            upper.append(point)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }
}
