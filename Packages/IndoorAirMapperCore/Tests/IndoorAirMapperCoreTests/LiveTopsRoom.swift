import XCTest
import simd
@testable import IndoorAirMapperCore

/// Made-up rooms for the second review of task 108 (none of the owner's): a 3 m by 3 m room with its floor 1.25 m
/// under the origin, and the furniture each scenario names.
struct LiveTopsRoom {
    static let floorY: Float = -1.25
    static let up = SIMD3<Float>(0, 1, 0)
    private static let date = Date(timeIntervalSince1970: 0)

    static func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    static func flat(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(x, y, z, 1)
        return try SpatialTransform(validating: matrix)
    }

    static func walls() throws -> [RoomSurface] {
        let middle = floorY + 1.2
        return [
            RoomSurface(kind: .wall, transform: try transform(1.5, middle, 0), dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(1.5, middle, 3), dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(0, middle, 1.5).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(3, middle, 1.5).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .floor, transform: try flat(1.5, floorY, 1.5), dimensions: CodableVector3(x: 3, y: 3, z: 0)),
        ]
    }

    /// A box standing on the floor, `height` high, its top at `floorY + height`.
    static func standing(_ category: String, x: Float, z: Float, width: Float, depth: Float, height: Float) throws -> RoomObject {
        RoomObject(category: category, transform: try transform(x, floorY + height / 2, z),
                   dimensions: CodableVector3(x: width, y: height, z: depth))
    }

    static func room(_ objects: [RoomObject]) throws -> RoomGeometry {
        RoomGeometry(source: .fixture, surfaces: try walls(), objects: objects, capturedAt: date)
    }

    /// A flat level surface at `y` over x and z ranges, read by simulated raycasts.
    struct Surface {
        var y: Float
        var x: ClosedRange<Float>
        var z: ClosedRange<Float>

        func holds(_ x: Float, _ z: Float) -> Bool { self.x.contains(x) && self.z.contains(z) }
    }

    /// Where a ray from `origin` toward `through` (or straight down) first meets one of `surfaces`, or the floor.
    static func cast(from origin: SIMD3<Float>, toward through: SIMD3<Float>, surfaces: [Surface]) -> MonitorSpotLiveTops.Hit? {
        let direction = simd_normalize(through - origin)
        var best: (t: Float, point: SIMD3<Float>)?
        for surface in surfaces + [Surface(y: floorY, x: -10...10, z: -10...10)] where direction.y < -1e-4 {
            let t = (surface.y - origin.y) / direction.y
            guard t > 0 else { continue }
            let point = origin + t * direction
            guard surface.holds(point.x, point.z), t < (best?.t ?? .infinity) else { continue }
            best = (t, point)
        }
        return best.map { MonitorSpotLiveTops.Hit(position: $0.point, normal: up) }
    }

    /// Runs the camera screen's looks for `seconds`, ten a second, with the camera at `camera` and every ray met by
    /// `surfaces`. Returns how many looks happened. With `castsStraightDown` false every ray straight down meets
    /// nothing, so only the camera's rays read.
    @discardableResult
    static func look(_ live: inout MonitorSpotLiveTops, from camera: SIMD3<Float>, at surfaces: [Surface],
                     start: TimeInterval, seconds: TimeInterval, inView: (SIMD3<Float>) -> Bool = { _ in true },
                     castsStraightDown: Bool = true) -> Int {
        var looks = 0
        var now = start
        while now < start + seconds - 1e-9 {
            if let probe = live.nextProbe(at: now, from: camera, inView: inView) {
                looks += 1
                let hit = live.reading(for: probe, inView: inView) { ray in
                    switch ray {
                    case .fromTheCamera(let point): return cast(from: camera, toward: point, surfaces: surfaces)
                    case .straightDown(let origin):
                        guard castsStraightDown else { return nil }
                        return cast(from: origin, toward: origin - SIMD3(0, 1, 0), surfaces: surfaces)
                    }
                }
                live.probed(probe, hit: hit, inView: inView(probe.point), at: now)
            }
            now += 0.1
        }
        return looks
    }
}
