import Foundation
import simd
@testable import IndoorAirMapperCore

/// Rooms with several doors and windows for the door and window state tests.
enum OpeningTestRooms {
    static let start = Date(timeIntervalSince1970: 1_790_000_000)

    /// The demo classroom (8 m by 6 m, walls at x = +-4 and z = +-3) with its door and window,
    /// plus a second door near the west end of the north wall and a window in the west wall.
    static func classroom() throws -> RoomGeometry {
        var geometry = DemoClassroom.make(now: start).geometry
        let northDoor = RoomSurface(
            id: UUID(uuidString: "0a300000-0000-4000-8000-000000000001") ?? UUID(),
            kind: .door,
            transform: try transform(yaw: .pi, at: SIMD3(-3.2, 1.05, 3)),
            dimensions: CodableVector3(x: 0.9, y: 2.1, z: 0),
            confidence: .high,
            doorIsOpen: true
        )
        let westWindow = RoomSurface(
            id: UUID(uuidString: "0a300000-0000-4000-8000-000000000002") ?? UUID(),
            kind: .window,
            transform: try transform(yaw: .pi / 2, at: SIMD3(-4, 1.6, 0.5)),
            dimensions: CodableVector3(x: 1.2, y: 1.2, z: 0),
            confidence: .high
        )
        geometry.surfaces += [northDoor, westWindow]
        return geometry
    }

    static var southDoorID: UUID { surfaceID(DemoClassroom.FixedID.door) }
    static var eastWindowID: UUID { surfaceID(DemoClassroom.FixedID.window) }
    static var northDoorID: UUID { UUID(uuidString: "0a300000-0000-4000-8000-000000000001") ?? UUID() }
    static var westWindowID: UUID { UUID(uuidString: "0a300000-0000-4000-8000-000000000002") ?? UUID() }

    static func surface(_ id: UUID, in geometry: RoomGeometry) -> RoomSurface? {
        geometry.surfaces.first { $0.id == id }
    }

    /// The same room turned about world up and moved, as a second scan of it could be.
    static func rotated(_ geometry: RoomGeometry, radians: Float, offset: SIMD3<Float>) throws -> RoomGeometry {
        let rotation = simd_float4x4(simd_quatf(angle: radians, axis: SIMD3(0, 1, 0)))
        var translation = matrix_identity_float4x4
        translation.columns.3 = SIMD4<Float>(offset, 1)
        var turned = geometry
        turned.surfaces = try geometry.surfaces.map { surface in
            var copy = surface
            copy.transform = try SpatialTransform(validating: translation * rotation * surface.transform.simdMatrix)
            return copy
        }
        return turned
    }

    static func room(doors: OpeningState = .unknown, windows: OpeningState = .unknown) -> RoomRecord {
        RoomRecord(
            projectID: UUID(),
            name: "Room",
            doorState: doors,
            windowState: windows,
            createdAt: start,
            updatedAt: start
        )
    }

    private static func surfaceID(_ text: String) -> UUID {
        UUID(uuidString: text) ?? UUID()
    }

    private static func transform(yaw: Float, at position: SIMD3<Float>) throws -> SpatialTransform {
        var matrix = simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)))
        matrix.columns.3 = SIMD4<Float>(position, 1)
        return try SpatialTransform(validating: matrix)
    }
}
