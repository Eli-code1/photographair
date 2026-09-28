import Foundation
import simd
@testable import IndoorAirMapperCore

/// A made-up room shaped like the owner's room "Frog" (task 34), built by hand so his data never enters the
/// repository. Seen from above: the main room spans x -3...2.2 and z 0...3.9. The alcove spans x 0.3...2.2 and
/// z -1.2...0, closed at the back (z -1.2), at the left (x 0.3), and at the right (x 2.2, the main room's right
/// wall), open to the main room at z 0. A desk on legs fills the alcove against its back wall, a chair stands in
/// front of it. A floor register is under the desk near its right end, a return 2.06 m up on the alcove's back
/// wall, and an exhaust 1.92 m up on the far long wall of the main room.
enum AlcoveTestRoom {
    static let height: Float = 2.5
    static let deskCenter = SIMD3<Float>(1.25, 0.38, -0.75)
    static let deskSize = SIMD3<Float>(1.88, 0.76, 0.88)
    static var deskFront: Float { deskCenter.z + deskSize.z / 2 }
    static let registerPosition = SIMD3<Float>(1.9, 0.013, -0.9)
    /// The walls seen from above, in order around the room.
    static let outline: [SIMD2<Float>] = [SIMD2(-3, 0), SIMD2(0.3, 0), SIMD2(0.3, -1.2), SIMD2(2.2, -1.2), SIMD2(2.2, 3.9), SIMD2(-3, 3.9)]
    /// The middle of the main room's free floor.
    static let mainRoomMiddle = SIMD2<Float>(-0.4, 1.95)

    static func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>, height: Float = height) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        let yaw = atan2(along.x, along.y) + .pi / 2
        return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, height / 2, middle.y), width: simd_length(along), height: height, yaw: yaw)
    }

    static func floor(minimum: SIMD2<Float>, maximum: SIMD2<Float>) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        let center = (minimum + maximum) / 2
        matrix.columns.3 = SIMD4(center.x, 0, center.y, 1)
        let size = maximum - minimum
        return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: size.x, y: size.y, z: 0))
    }

    static func geometry() throws -> RoomGeometry {
        var surfaces = try zip(outline, outline.dropFirst() + [outline[0]]).map { try wall($0, $1) }
        surfaces.append(try floor(minimum: SIMD2(-3, -1.2), maximum: SIMD2(2.2, 3.9)))
        let desk = try AirflowTestRooms.object("table", center: deskCenter, size: deskSize)
        let chair = try AirflowTestRooms.object("chair", center: SIMD3(1.6, 0.45, 0.35), size: SIMD3(0.6, 0.9, 0.6))
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: [desk, chair], capturedAt: AirflowTestRooms.date)
    }

    static func register(at position: SIMD3<Float> = registerPosition) throws -> HVACAnnotation {
        var vent = try AirflowTestRooms.vent(.supply, at: position, pattern: .unknown, surfaceNormal: SIMD3(0, 1, 0))
        vent.widthMeters = 0.42
        vent.heightMeters = 0.11
        return vent
    }

    static func vents() throws -> (supply: HVACAnnotation, returnVent: HVACAnnotation, exhaust: HVACAnnotation) {
        (
            try register(),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(1.2, 2.06, -1.19), surfaceNormal: SIMD3(0, 0, 1)),
            try AirflowTestRooms.vent(.exhaust, at: SIMD3(-1.6, 1.92, 3.89), surfaceNormal: SIMD3(0, 0, -1))
        )
    }

    /// Distance seen from above from `point` to the nearest wall of the outline.
    static func distanceToWalls(_ point: SIMD3<Float>) -> Float {
        let flat = SIMD2(point.x, point.z)
        return zip(outline, outline.dropFirst() + [outline[0]]).map { a, b in
            let along = b - a
            let share = min(1, max(0, simd_dot(flat - a, along) / simd_length_squared(along)))
            return simd_distance(flat, a + share * along)
        }.min() ?? .infinity
    }
}
