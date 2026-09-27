import Foundation
import simd

/// Everything `DemoClassroom` builds, ready to hand to a `ProjectStoring` or to encode straight to a
/// fixture file.
public struct DemoProjectBundle: Sendable {
    public var project: Project
    public var room: RoomRecord
    public var geometry: RoomGeometry
    public var annotations: RoomAnnotations
    public var airflow: AirflowDocument

    public init(project: Project, room: RoomRecord, geometry: RoomGeometry, annotations: RoomAnnotations, airflow: AirflowDocument) {
        self.project = project
        self.room = room
        self.geometry = geometry
        self.annotations = annotations
        self.airflow = airflow
    }
}

/// A reusable sample room, "Demo Classroom", so the review screens, exports, and tests all have
/// something to show without a live RoomPlan scan (spec §148). Every measurement below is made up for
/// demonstration, never derived from a capture, which is why every provenance is `.fixture`.
///
/// Coordinates: 8 m (X) by 6 m (Z) by 3 m (Y), floor at y = 0, centered on the world origin, matching
/// ARKit's right-handed, +Y-up world space (spec §146, §147).
public enum DemoClassroom {
    public static let projectName = "Demo Classroom"

    // Fixed so the checked-in fixture JSON (spec §109) stays valid between regenerations.
    private enum FixedID {
        static let project = "b3d13a10-0000-4000-8000-000000000001"
        static let room = "b3d13a10-0000-4000-8000-000000000002"
        static let wallSouth = "b3d13a10-0000-4000-8000-000000000010"
        static let wallNorth = "b3d13a10-0000-4000-8000-000000000011"
        static let wallEast = "b3d13a10-0000-4000-8000-000000000012"
        static let wallWest = "b3d13a10-0000-4000-8000-000000000013"
        static let floor = "b3d13a10-0000-4000-8000-000000000014"
        static let door = "b3d13a10-0000-4000-8000-000000000015"
        static let window = "b3d13a10-0000-4000-8000-000000000016"
        static let table = "b3d13a10-0000-4000-8000-000000000020"
        static let storage = "b3d13a10-0000-4000-8000-000000000021"
        static let sampler104 = "b3d13a10-0000-4000-8000-000000000030"
        static let sampler105 = "b3d13a10-0000-4000-8000-000000000031"
        static let supplyA = "b3d13a10-0000-4000-8000-000000000040"
        static let supplyB = "b3d13a10-0000-4000-8000-000000000041"
        static let returnVent = "b3d13a10-0000-4000-8000-000000000042"
    }

    // Half-extents of the room, used to place walls and the floor.
    private static let halfWidthX: Float = 4    // 8 m room width
    private static let halfLengthZ: Float = 3   // 6 m room length
    private static let roomHeight: Float = 3

    public static func make(now: Date = Date()) -> DemoProjectBundle {
        let projectID = fixedUUID(FixedID.project)
        let roomID = fixedUUID(FixedID.room)

        let project = Project(
            id: projectID,
            name: projectName,
            site: "Demo Building",
            investigator: "Demo Investigator",
            date: now,
            notes: "Reusable sample project for previews and tests. No live scan was performed.",
            roomIDs: [roomID],
            createdAt: now,
            updatedAt: now
        )

        let room = RoomRecord(
            id: roomID,
            projectID: projectID,
            name: "Classroom 101",
            roomNumber: "101",
            building: "Demo Building",
            floor: "1",
            approximateOccupancy: 24,
            activity: "Lecture",
            doorState: .closed,
            windowState: .closed,
            hvacOperatingState: .on,
            scanStatus: .complete,
            geometrySource: .fixture,
            scanCompletedAt: now,
            createdAt: now,
            updatedAt: now
        )

        return DemoProjectBundle(
            project: project,
            room: room,
            geometry: makeGeometry(now: now),
            annotations: makeAnnotations(roomID: roomID, now: now),
            airflow: AirflowDocument(roomID: roomID)
        )
    }

    /// Writes the whole bundle into `store`, in the dependency order every `ProjectStoring`
    /// implementation requires (a project before its room, a room before its annotations).
    @discardableResult
    public static func install(into store: any ProjectStoring, now: Date = Date()) async throws -> DemoProjectBundle {
        let bundle = make(now: now)
        try await store.saveProject(bundle.project)
        try await store.saveRoom(bundle.room)
        try await store.saveGeometry(bundle.geometry, projectID: bundle.project.id, roomID: bundle.room.id)
        try await store.saveAnnotations(bundle.annotations, projectID: bundle.project.id)
        try await store.saveAirflow(bundle.airflow, projectID: bundle.project.id)
        return bundle
    }

    // MARK: Geometry

    private static func makeGeometry(now: Date) -> RoomGeometry {
        let identity = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        let halfHeight = roomHeight / 2

        // The wall on the south (-Z) side needs no rotation: a surface's local Z axis already points
        // toward world +Z at identity orientation, which is into the room from this wall.
        let wallSouth = RoomSurface(
            id: fixedUUID(FixedID.wallSouth),
            kind: .wall,
            transform: transform(rotation: identity, translation: SIMD3(0, halfHeight, -halfLengthZ)),
            dimensions: CodableVector3(x: halfWidthX * 2, y: roomHeight, z: 0),
            confidence: .high
        )
        // 180 degrees about Y flips local Z to world -Z, into the room from the north (+Z) wall.
        let wallNorth = RoomSurface(
            id: fixedUUID(FixedID.wallNorth),
            kind: .wall,
            transform: transform(rotation: simd_quatf(angle: .pi, axis: SIMD3(0, 1, 0)), translation: SIMD3(0, halfHeight, halfLengthZ)),
            dimensions: CodableVector3(x: halfWidthX * 2, y: roomHeight, z: 0),
            confidence: .high
        )
        // -90 degrees about Y maps local Z to world -X, into the room from the east (+X) wall, and
        // local X to world Z so the wall's width spans the room's depth.
        let wallEast = RoomSurface(
            id: fixedUUID(FixedID.wallEast),
            kind: .wall,
            transform: transform(rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 1, 0)), translation: SIMD3(halfWidthX, halfHeight, 0)),
            dimensions: CodableVector3(x: halfLengthZ * 2, y: roomHeight, z: 0),
            confidence: .high
        )
        // +90 degrees about Y maps local Z to world +X, into the room from the west (-X) wall.
        let wallWest = RoomSurface(
            id: fixedUUID(FixedID.wallWest),
            kind: .wall,
            transform: transform(rotation: simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0)), translation: SIMD3(-halfWidthX, halfHeight, 0)),
            dimensions: CodableVector3(x: halfLengthZ * 2, y: roomHeight, z: 0),
            confidence: .high
        )
        // -90 degrees about X maps local Z to world +Y, so the floor's normal faces up into the room
        // (the same rotation RoomPlan-style floors use, matching RoomSurfaceGeometryTests).
        let floorSurface = RoomSurface(
            id: fixedUUID(FixedID.floor),
            kind: .floor,
            transform: transform(rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)), translation: SIMD3(0, 0, 0)),
            dimensions: CodableVector3(x: halfWidthX * 2, y: halfLengthZ * 2, z: 0),
            confidence: .high
        )
        // Standard door height, centered on the south wall, resting on the floor.
        let doorHeight: Float = 2.1
        let door = RoomSurface(
            id: fixedUUID(FixedID.door),
            kind: .door,
            transform: transform(rotation: identity, translation: SIMD3(0, doorHeight / 2, -halfLengthZ)),
            dimensions: CodableVector3(x: 0.9, y: doorHeight, z: 0),
            confidence: .high,
            doorIsOpen: false,
            parentID: wallSouth.id
        )
        // A window in the east wall, sill height 1.0 m, sharing the wall's rotation and normal.
        let window = RoomSurface(
            id: fixedUUID(FixedID.window),
            kind: .window,
            transform: transform(rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 1, 0)), translation: SIMD3(halfWidthX, 1.6, 1.0)),
            dimensions: CodableVector3(x: 1.5, y: 1.2, z: 0),
            confidence: .high,
            parentID: wallEast.id
        )

        let table = RoomObject(
            id: fixedUUID(FixedID.table),
            category: "table",
            transform: transform(translation: SIMD3(0, 0.375, 0)),
            dimensions: CodableVector3(x: 1.6, y: 0.75, z: 0.8),
            confidence: .medium
        )
        let storage = RoomObject(
            id: fixedUUID(FixedID.storage),
            category: "storage",
            transform: transform(translation: SIMD3(-3.5, 0.9, 2.5)),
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

    // MARK: Annotations

    private static func makeAnnotations(roomID: UUID, now: Date) -> RoomAnnotations {
        let samplerProvenance = AnnotationProvenance(
            placementMethod: .fixture,
            classificationMethod: .userEntered,
            detectionMethod: .notApplicable,
            estimated: false
        )
        let hvacProvenance = AnnotationProvenance(
            placementMethod: .fixture,
            classificationMethod: .userConfirmed,
            detectionMethod: .notApplicable,
            estimated: false
        )

        let ae104 = SamplerAnnotation(
            id: fixedUUID(FixedID.sampler104),
            samplerID: "AE-104",
            samplerType: "AerosolSense",
            transform: transform(translation: SIMD3(1.0, 0.95, 0.5)),
            createdAt: now,
            updatedAt: now,
            provenance: samplerProvenance
        )
        let ae105 = SamplerAnnotation(
            id: fixedUUID(FixedID.sampler105),
            samplerID: "AE-105",
            samplerType: "AerosolSense",
            transform: transform(translation: SIMD3(-2.0, 1.2, -1.0)),
            createdAt: now,
            updatedAt: now,
            provenance: samplerProvenance
        )

        // Ceiling diffusers: rotating +90 degrees about X maps local Z to world -Y, facing down.
        let ceilingRotation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        let supplyA = HVACAnnotation(
            id: fixedUUID(FixedID.supplyA),
            type: .supply,
            transform: transform(rotation: ceilingRotation, translation: SIMD3(-2.5, 3.0, 0)),
            widthMeters: 0.61,
            heightMeters: 0.61,
            surfaceNormal: CodableVector3(x: 0, y: -1, z: 0),
            dischargePattern: .fourWay,
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: now,
            updatedAt: now,
            provenance: hvacProvenance
        )
        let supplyB = HVACAnnotation(
            id: fixedUUID(FixedID.supplyB),
            type: .supply,
            transform: transform(rotation: ceilingRotation, translation: SIMD3(1.5, 3.0, 1.5)),
            widthMeters: 0.61,
            heightMeters: 0.61,
            surfaceNormal: CodableVector3(x: 0, y: -1, z: 0),
            direction: CodableVector3(x: 0, y: -1, z: 0),
            dischargePattern: .downward,
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: now,
            updatedAt: now,
            provenance: hvacProvenance
        )
        // Same rotation as the east wall, so its normal matches the wall it is set into.
        let returnVent = HVACAnnotation(
            id: fixedUUID(FixedID.returnVent),
            type: .returnAir,
            transform: transform(rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 1, 0)), translation: SIMD3(3.99, 2.4, -2.0)),
            widthMeters: 0.84,
            heightMeters: 0.25,
            surfaceNormal: CodableVector3(x: -1, y: 0, z: 0),
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: now,
            updatedAt: now,
            provenance: hvacProvenance
        )

        return RoomAnnotations(roomID: roomID, samplers: [ae104, ae105], hvac: [supplyA, supplyB, returnVent])
    }

    // MARK: Helpers

    /// Falls back to a random UUID rather than force-unwrapping, though every string above is a
    /// literal known to be valid.
    private static func fixedUUID(_ string: String) -> UUID {
        UUID(uuidString: string) ?? UUID()
    }

    /// `SpatialTransform`'s initializers all throw (they reject non-finite input), but every matrix
    /// built here is a literal, known-finite rotation and translation, so a validation failure can
    /// never actually happen. Falling back to `.identity` keeps this function non-throwing, as the
    /// fixed `DemoClassroom.make` signature requires, without a force unwrap or `try!`.
    private static func transform(rotation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), translation: SIMD3<Float>) -> SpatialTransform {
        var matrix = simd_float4x4(rotation)
        matrix.columns.3 = SIMD4<Float>(translation, 1)
        return (try? SpatialTransform(validating: matrix)) ?? .identity
    }
}
