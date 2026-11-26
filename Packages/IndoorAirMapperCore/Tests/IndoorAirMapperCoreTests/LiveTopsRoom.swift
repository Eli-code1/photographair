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
}
