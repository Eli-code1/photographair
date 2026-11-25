import Foundation
import simd

/// Everything `DemoClassroom` builds, ready to hand to a `ProjectStoring` or to encode straight to a
/// fixture file.
public struct DemoProjectBundle: Equatable, Sendable {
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
        /// Task b103: the demo room's sample CO2 reading (`DemoClassroom+CO2Reading.swift`).
        static let co2Reading = "b3d13a10-0000-4000-8000-000000000050"
    }

    // Half-extents of the room, used to place walls and the floor.
    static let halfWidthX: Float = 4    // 8 m room width
    static let halfLengthZ: Float = 3   // 6 m room length
    static let roomHeight: Float = 3

    /// The contract fixes `make(now:)` as non-throwing, but every position in the demo room is built
    /// from a `SpatialTransform`, whose initializers all throw, and from a fixed UUID string, which
    /// could in principle fail to parse. Rather than swallow either failure and substitute `(0,0,0)`
    /// or a random id (an app-wide rule this package never breaks: a fallback position is never
    /// invented), `make(now:)` delegates to the throwing `build(now:)` and, only if that throws, logs
    /// the failure and returns an empty room instead of a room full of misplaced objects.
    public static func make(now: Date = Date()) -> DemoProjectBundle {
        do {
            return try build(now: now)
        } catch {
            AppLog.app.error("Demo Classroom fixture data failed to build (\(String(describing: error), privacy: .public)); returning an empty room instead of guessing a position.")
            return emptyFallbackBundle(now: now)
        }
    }

    /// Builds the real demo room. Every transform and id below is a literal known to be valid, so this
    /// should never actually throw, but it is written as if it could: no `try?`, no `??` fallback, so
    /// a future bad literal fails loudly here instead of silently shipping wrong data.
    static func build(now: Date) throws -> DemoProjectBundle {
        let projectID = try fixedUUID(FixedID.project)
        let roomID = try fixedUUID(FixedID.room)

        let project = Project(
            id: projectID,
            name: projectName,
            site: "Demo Building",
            investigator: "Demo Investigator",
            date: now,
            notes: "A sample classroom to show how PhotographAir works. Nobody scanned it: the room, vents and samplers are made up.",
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
            geometry: try makeGeometry(now: now),
            annotations: try makeAnnotations(roomID: roomID, now: now),
            airflow: AirflowDocument(roomID: roomID)
        )
    }

    /// What `make(now:)` returns if `build(now:)` ever throws: a real project (so the app still has
    /// something to open), but a room with no geometry and no annotations rather than one with
    /// invented, misplaced positions. Uses fresh ids instead of the fixed ones, since if a fixed id
    /// literal is what failed to parse, there is nothing safe left to reuse from it.
    static func emptyFallbackBundle(now: Date) -> DemoProjectBundle {
        let projectID = UUID()
        let roomID = UUID()
        let project = Project(id: projectID, name: projectName, date: now, roomIDs: [roomID], createdAt: now, updatedAt: now)
        let room = RoomRecord(id: roomID, projectID: projectID, name: "Classroom 101", createdAt: now, updatedAt: now)
        return DemoProjectBundle(
            project: project,
            room: room,
            geometry: RoomGeometry(source: .fixture, capturedAt: now),
            annotations: RoomAnnotations(roomID: roomID),
            airflow: AirflowDocument(roomID: roomID)
        )
    }

    /// Writes the whole bundle into `store`, in the dependency order every `ProjectStoring`
    /// implementation requires (a project before its room, a room before its annotations).
    /// Audit APP-15: the room's model goes last, so a demo whose room has its model is whole (`installIfNeeded`).
    @discardableResult
    public static func install(into store: any ProjectStoring, now: Date = Date()) async throws -> DemoProjectBundle {
        let bundle = make(now: now)
        try await store.saveProject(bundle.project)
        try await saveTheRest(of: bundle, into: store)
        return bundle
    }

    /// Everything after project.json, the model last.
    private static func saveTheRest(of bundle: DemoProjectBundle, into store: any ProjectStoring) async throws {
        try await store.saveRoom(bundle.room)
        try await store.saveAnnotations(bundle.annotations, projectID: bundle.project.id)
        try await store.saveAirflow(bundle.airflow, projectID: bundle.project.id)
        try await store.saveGeometry(bundle.geometry, projectID: bundle.project.id, roomID: bundle.room.id)
    }

    /// The demo's fixed ids: it is found by these, never by its name (audit GEOM-4).
    public static let projectID = UUID(uuidString: FixedID.project) ?? UUID()
    public static let roomID = UUID(uuidString: FixedID.room) ?? UUID()

    public enum InstallOutcome: Equatable, Sendable {
        /// The demo wasn't there and now is.
        case installed(DemoProjectBundle)
        /// An install cut short was finished: the project was kept as it was, the demo room saved again.
        case repaired(DemoProjectBundle)
        /// The demo is there and whole, whatever its name now and whatever was changed in it: nothing written.
        case alreadyThere
    }

    /// Load Demo Project and Look at the Demo Room. Audit GEOM-4: "already there" goes by the fixed project id, so a
    /// demo that was renamed and added to is never written over. Audit APP-15: a demo whose room has no model is an
    /// install cut short (the model is saved last), and is finished; its project.json stays, so a room the person
    /// added stays listed. A project file that can't be read is not written over: the error goes to the caller.
    public static func installIfNeeded(into store: any ProjectStoring, now: Date = Date()) async throws -> InstallOutcome {
        let existing: Project
        do {
            existing = try await store.loadProject(id: projectID)
        } catch PersistenceError.projectNotFound {
            return .installed(try await install(into: store, now: now))
        }
        if existing.roomIDs.contains(roomID),
           (try? await store.loadRoom(projectID: projectID, roomID: roomID)) != nil,
           (try? await store.loadGeometry(projectID: projectID, roomID: roomID)) != nil {
            return .alreadyThere
        }
        let bundle = make(now: now)
        try await saveTheRest(of: bundle, into: store)
        var repaired = bundle
        repaired.project = (try? await store.loadProject(id: projectID)) ?? existing
        return .repaired(repaired)
    }

    // MARK: Shared helpers

    /// Parses a literal from `FixedID` without a force unwrap. Every string passed in is known to be
    /// valid, so this should never actually throw, but a bad literal is a build failure (caught by
    /// `make(now:)`), never a silently substituted random id: a demo sampler with the "wrong" id would
    /// break the checked-in fixture JSON with no signal that anything had gone wrong.
    static func fixedUUID(_ string: String) throws -> UUID {
        guard let uuid = UUID(uuidString: string) else {
            throw DemoClassroomBuildError.invalidFixedUUID(string)
        }
        return uuid
    }

    /// `SpatialTransform`'s initializers all throw (they reject non-finite input), but every matrix
    /// built from this function is a literal, known-finite rotation and translation, so a validation
    /// failure can never actually happen. This still uses the throwing initializer with no fallback:
    /// `(0,0,0)` is never written as a stand-in position anywhere in this app, including here.
    static func transform(rotation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), translation: SIMD3<Float>) throws -> SpatialTransform {
        var matrix = simd_float4x4(rotation)
        matrix.columns.3 = SIMD4<Float>(translation, 1)
        return try SpatialTransform(validating: matrix)
    }
}

/// Thrown only if a literal inside `DemoClassroom` were ever wrong (a malformed UUID string or a
/// non-finite transform component). Every literal is fixed and known good, so this should never
/// actually happen in practice; it exists so `build(now:)` fails loudly instead of `make(now:)`
/// silently shipping a wrong demo room.
enum DemoClassroomBuildError: Error {
    case invalidFixedUUID(String)
}
