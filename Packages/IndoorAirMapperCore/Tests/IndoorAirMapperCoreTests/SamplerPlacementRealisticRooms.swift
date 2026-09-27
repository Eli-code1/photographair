import Foundation
import simd
@testable import IndoorAirMapperCore

/// Rooms shaped like real RoomPlan captures, written out by hand here (the owner's own scans are private and never
/// enter the repository). Real captures are rotated in world space, often have walls that do not close, a floor
/// below y = 0, one floor rectangle, low coffee tables, and sofas.
enum SamplerPlacementRealisticRooms {
    private static let date = PlacementTestRooms.date

    /// A 6.6 x 3.3 m porch-like room rotated about 17.5 degrees, floor at y = -0.56, three walls (one side open),
    /// a door, two windows, two sofas, a 0.52 m high coffee table, and a chair.
    static func porchLikeRoom() throws -> RoomGeometry {
        let yaw: Float = 0.305
        let rotation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        let center = SIMD3<Float>(0.45, 0, -0.07)
        let floorY: Float = -0.56
        let halfWidth: Float = 3.29
        let halfDepth: Float = 1.645
        func world(_ local: SIMD3<Float>) -> SIMD3<Float> { center + rotation.act(local) }
        func surface(_ kind: SurfaceKind, local: SIMD3<Float>, width: Float, height: Float, facing localYaw: Float) throws -> RoomSurface {
            try AirflowTestRooms.verticalSurface(kind, center: world(local), width: width, height: height, yaw: yaw + localYaw)
        }
        var floorMatrix = simd_float4x4(rotation * simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        floorMatrix.columns.3 = SIMD4<Float>(center.x, floorY, center.z, 1)
        let floor = RoomSurface(kind: .floor, transform: try SpatialTransform(validating: floorMatrix), dimensions: CodableVector3(x: 2 * halfWidth, y: 2 * halfDepth, z: 0))
        let wallHeight: Float = 2.5
        let wallMid = floorY + wallHeight / 2
        let surfaces = [
            floor,
            try surface(.wall, local: SIMD3(0, wallMid, -halfDepth), width: 2 * halfWidth, height: wallHeight, facing: 0),
            try surface(.wall, local: SIMD3(-halfWidth, wallMid, 0), width: 2 * halfDepth, height: wallHeight, facing: .pi / 2),
            try surface(.wall, local: SIMD3(halfWidth, wallMid, 0), width: 2 * halfDepth, height: wallHeight, facing: -.pi / 2),
            try surface(.door, local: SIMD3(0.5, floorY + 1.01, -halfDepth), width: 0.9, height: 2.02, facing: 0),
            try surface(.window, local: SIMD3(-1.5, floorY + 1.4, -halfDepth), width: 1.1, height: 1.4, facing: 0),
            try surface(.window, local: SIMD3(-halfWidth, floorY + 1.3, 0.3), width: 0.9, height: 1.5, facing: .pi / 2),
        ]
        func object(_ category: String, local: SIMD3<Float>, size: SIMD3<Float>) throws -> RoomObject {
            var matrix = simd_float4x4(rotation)
            let position = world(SIMD3(local.x, floorY + size.y / 2, local.z))
            matrix.columns.3 = SIMD4<Float>(position, 1)
            return RoomObject(category: category, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(size))
        }
        let objects = [
            try object("sofa", local: SIMD3(-2.2, 0, -1.1), size: SIMD3(0.9, 0.8, 0.9)),
            try object("sofa", local: SIMD3(-1.0, 0, -1.1), size: SIMD3(1.0, 0.86, 1.0)),
            try object("table", local: SIMD3(-1.4, 0, 0), size: SIMD3(1.07, 0.52, 0.68)),
            try object("chair", local: SIMD3(1.1, 0, 0.4), size: SIMD3(0.49, 0.99, 0.57)),
        ]
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: objects, capturedAt: date)
    }
}
