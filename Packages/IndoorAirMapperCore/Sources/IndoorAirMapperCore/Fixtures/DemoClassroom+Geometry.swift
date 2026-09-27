import Foundation
import simd

// The room shell: 4 walls, a floor, a door, a window, and 2 pieces of furniture. See the coordinate
// convention documented on `DemoClassroom` itself.
extension DemoClassroom {
    /// Throws (rather than substituting a fallback position) if any literal below were ever bad; see
    /// the comment on `DemoClassroom.build(now:)`.
    static func makeGeometry(now: Date) throws -> RoomGeometry {
        let identity = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        let halfHeight = roomHeight / 2

        // The wall on the south (-Z) side needs no rotation: a surface's local Z axis already points
        // toward world +Z at identity orientation, which is into the room from this wall.
        let wallSouth = RoomSurface(
            id: try fixedUUID(FixedID.wallSouth),
            kind: .wall,
            transform: try transform(rotation: identity, translation: SIMD3(0, halfHeight, -halfLengthZ)),
            dimensions: CodableVector3(x: halfWidthX * 2, y: roomHeight, z: 0),
            confidence: .high
        )
        // 180 degrees about Y flips local Z to world -Z, into the room from the north (+Z) wall.
        let wallNorth = RoomSurface(
            id: try fixedUUID(FixedID.wallNorth),
            kind: .wall,
            transform: try transform(rotation: simd_quatf(angle: .pi, axis: SIMD3(0, 1, 0)), translation: SIMD3(0, halfHeight, halfLengthZ)),
            dimensions: CodableVector3(x: halfWidthX * 2, y: roomHeight, z: 0),
            confidence: .high
        )
        // -90 degrees about Y maps local Z to world -X, into the room from the east (+X) wall, and
        // local X to world Z so the wall's width spans the room's depth.
        let wallEast = RoomSurface(
            id: try fixedUUID(FixedID.wallEast),
            kind: .wall,
            transform: try transform(rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 1, 0)), translation: SIMD3(halfWidthX, halfHeight, 0)),
            dimensions: CodableVector3(x: halfLengthZ * 2, y: roomHeight, z: 0),
            confidence: .high
        )
        // +90 degrees about Y maps local Z to world +X, into the room from the west (-X) wall.
        let wallWest = RoomSurface(
            id: try fixedUUID(FixedID.wallWest),
            kind: .wall,
            transform: try transform(rotation: simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0)), translation: SIMD3(-halfWidthX, halfHeight, 0)),
            dimensions: CodableVector3(x: halfLengthZ * 2, y: roomHeight, z: 0),
            confidence: .high
        )
        // -90 degrees about X maps local Z to world +Y, so the floor's normal faces up into the room
        // (the same rotation RoomPlan-style floors use, matching RoomSurfaceGeometryTests).
        let floorSurface = RoomSurface(
            id: try fixedUUID(FixedID.floor),
            kind: .floor,
            transform: try transform(rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)), translation: SIMD3(0, 0, 0)),
            dimensions: CodableVector3(x: halfWidthX * 2, y: halfLengthZ * 2, z: 0),
            confidence: .high
        )
        // Standard door height, centered on the south wall, resting on the floor.
        let doorHeight: Float = 2.1
        let door = RoomSurface(
            id: try fixedUUID(FixedID.door),
            kind: .door,
            transform: try transform(rotation: identity, translation: SIMD3(0, doorHeight / 2, -halfLengthZ)),
            dimensions: CodableVector3(x: 0.9, y: doorHeight, z: 0),
            confidence: .high,
            doorIsOpen: false,
            parentID: wallSouth.id
        )
        // A window in the east wall, sill height 1.0 m, sharing the wall's rotation and normal.
        let window = RoomSurface(
            id: try fixedUUID(FixedID.window),
            kind: .window,
            transform: try transform(rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 1, 0)), translation: SIMD3(halfWidthX, 1.6, 1.0)),
            dimensions: CodableVector3(x: 1.5, y: 1.2, z: 0),
            confidence: .high,
            parentID: wallEast.id
        )

        let table = RoomObject(
            id: try fixedUUID(FixedID.table),
            category: "table",
            transform: try transform(translation: SIMD3(0, 0.375, 0)),
            dimensions: CodableVector3(x: 1.6, y: 0.75, z: 0.8),
            confidence: .medium
        )
        let storage = RoomObject(
            id: try fixedUUID(FixedID.storage),
            category: "storage",
            transform: try transform(translation: SIMD3(-3.5, 0.9, 2.5)),
            dimensions: CodableVector3(x: 0.9, y: 1.8, z: 0.45),
            confidence: .medium
        )

        return RoomGeometry(
            source: .fixture,
            surfaces: [wallSouth, wallNorth, wallEast, wallWest, floorSurface, door, window],
            objects: [table, storage],
            capturedAt: now
        )
    }
}
