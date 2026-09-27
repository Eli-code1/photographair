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
///
/// Split across three files by responsibility: this file (the public entry points and shared
/// building blocks), `DemoClassroom+Geometry.swift` (walls, floor, door, window, furniture), and
/// `DemoClassroom+Annotations.swift` (samplers and HVAC).
public enum DemoClassroom {
    public static let projectName = "Demo Classroom"

    // Fixed so the checked-in fixture JSON (spec §109) stays valid between regenerations. Internal
    // (not private) so the geometry and annotation builders in the other two files can share it.
    enum FixedID {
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
    static let halfWidthX: Float = 4    // 8 m room width
    static let halfLengthZ: Float = 3   // 6 m room length
    static let roomHeight: Float = 3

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

    // MARK: Shared helpers

    /// Falls back to a random UUID rather than force-unwrapping, though every string passed in from
    /// `FixedID` is a literal known to be valid.
    static func fixedUUID(_ string: String) -> UUID {
        UUID(uuidString: string) ?? UUID()
    }

    /// `SpatialTransform`'s initializers all throw (they reject non-finite input), but every matrix
    /// built from this function is a literal, known-finite rotation and translation, so a validation
    /// failure can never actually happen. Falling back to `.identity` keeps this function
    /// non-throwing, as the fixed `DemoClassroom.make` signature requires, without a force unwrap or
    /// `try!`.
    static func transform(rotation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), translation: SIMD3<Float>) -> SpatialTransform {
        var matrix = simd_float4x4(rotation)
        matrix.columns.3 = SIMD4<Float>(translation, 1)
        return (try? SpatialTransform(validating: matrix)) ?? .identity
    }
}
