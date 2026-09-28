import CoreGraphics
import Foundation
import simd

/// The small map of "Show in Room" (Task 18 fix round 3): the room seen from above, with doors and
/// windows as marks on its outline, every candidate as a numbered dot, and the camera as a wedge.
/// North is not known, so there is no compass: the map is turned so that the longest wall is
/// horizontal. It keeps its handedness (seen from above, not mirrored).
public enum HVACCandidateMiniMap {
    public static let paddingPoints: CGFloat = 10

    public struct Marker: Sendable {
        public var id: UUID
        public var number: Int
        public var position: SIMD3<Float>
        public var isHighlighted: Bool

        public init(id: UUID, number: Int, position: SIMD3<Float>, isHighlighted: Bool) {
            self.id = id
            self.number = number
            self.position = position
            self.isHighlighted = isHighlighted
        }
    }

    public struct CameraMark: Sendable {
        public var position: SIMD3<Float>
        public var forward: SIMD3<Float>

        public init(position: SIMD3<Float>, forward: SIMD3<Float>) {
            self.position = position
            self.forward = forward
        }
    }

    public struct Dot: Sendable {
        public var id: UUID
        public var number: Int
        public var point: CGPoint
        public var isHighlighted: Bool
    }

    public struct Layout: Sendable {
        /// The walls' outline, in map points (origin top left).
        public var outline: [CGPoint]
        public var doors: [(CGPoint, CGPoint)]
        public var windows: [(CGPoint, CGPoint)]
        public var dots: [Dot]
        /// Where the camera stands and the direction it looks (radians, screen coordinates: 0 is
        /// to the right, positive turns toward the bottom of the map).
        public var camera: (point: CGPoint, angleRadians: CGFloat)?
        public var longestWall: (CGPoint, CGPoint)?
    }

    /// Nil when the room has no walls to draw.
    public static func layout(room: RoomGeometry, markers: [Marker], camera: CameraMark?, size: CGSize) -> Layout? {
        guard size.width > 2 * paddingPoints, size.height > 2 * paddingPoints,
              let outline = RoomOutline(geometry: room),
              let longest = outline.walls.max(by: { simd_distance($0.0, $0.1) < simd_distance($1.0, $1.1) }) else { return nil }
        let direction = longest.1 - longest.0
        let angle = atan2(direction.y, direction.x)
        let cosine = cos(-angle), sine = sin(-angle)
        func turn(_ point: SIMD2<Float>) -> SIMD2<Float> {
            SIMD2(point.x * cosine - point.y * sine, point.x * sine + point.y * cosine)
        }
        func flat(_ point: SIMD3<Float>) -> SIMD2<Float> { SIMD2(point.x, point.z) }

        let hull = outline.hull.map(turn)
        let markerPoints = markers.map { turn(flat($0.position)) }
        let cameraPoint = camera.map { turn(flat($0.position)) }
        // Candidates and the camera are inside the room, but a candidate from a poor scan may not
        // be; the map is fitted around all of them, so nothing is clipped.
        let everything = hull + markerPoints + (cameraPoint.map { [$0] } ?? [])
        guard let first = everything.first else { return nil }
        let low = everything.reduce(first) { simd_min($0, $1) }
        let high = everything.reduce(first) { simd_max($0, $1) }
        let span = simd_max(high - low, SIMD2<Float>(repeating: 0.01))
        let usable = SIMD2<Float>(Float(size.width - 2 * paddingPoints), Float(size.height - 2 * paddingPoints))
        let scale = min(usable.x / span.x, usable.y / span.y)
        let offset = (usable - span * scale) / 2 + Float(paddingPoints)
        // Seen from above with x to the right, world +Z points to the bottom of the map.
        func mapped(_ point: SIMD2<Float>) -> CGPoint {
            let value = (point - low) * scale + offset
            return CGPoint(x: CGFloat(value.x), y: CGFloat(value.y))
        }
        func openings(_ kind: SurfaceKind) -> [(CGPoint, CGPoint)] {
            room.surfaces.filter { $0.kind == kind }.compactMap { surface in
                let bottom = surface.worldCorners.sorted { $0.y < $1.y }.prefix(2)
                guard bottom.count == 2 else { return nil }
                let points = Array(bottom)
                return (mapped(turn(flat(points[0]))), mapped(turn(flat(points[1]))))
            }
        }
        let cameraMark: (point: CGPoint, angleRadians: CGFloat)? = camera.flatMap { mark in
            guard let point = cameraPoint else { return nil }
            let forward = turn(flat(mark.forward))
            guard simd_length(forward) > 1e-4 else { return (mapped(point), 0) }
            return (mapped(point), CGFloat(atan2(forward.y, forward.x)))
        }
        return Layout(
            outline: hull.map(mapped),
            doors: openings(.door),
            windows: openings(.window),
            dots: zip(markers, markerPoints).map { Dot(id: $0.id, number: $0.number, point: mapped($1), isHighlighted: $0.isHighlighted) },
            camera: cameraMark,
            longestWall: (mapped(turn(longest.0)), mapped(turn(longest.1)))
        )
    }
}
