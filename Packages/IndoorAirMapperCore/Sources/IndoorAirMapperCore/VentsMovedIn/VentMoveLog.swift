import Foundation
import simd

/// Where a vent that was moved into the room came from: the way it was being saved when it was found outside.
public enum VentMoveSource: String, Codable, Sendable, CaseIterable {
    /// Placed with the camera on the room's camera screen.
    case cameraPlacement
    /// Moved with the camera.
    case cameraMove
    /// Turned on its surface (the camera screen's Rotate).
    case turned
    /// Changed in a form.
    case edited
    /// An outline tapped during the scan, saved from "Marked during the scan".
    case scanOutlineKept
    /// A vent the app found in the scan, kept from the list of what it found.
    case scanCandidateKept
    /// Placed with a tap on the room model in Review in 3D.
    case reviewPlacement
    /// Moved in Review in 3D.
    case reviewMove
    /// Already saved outside, found when the room was opened (a room saved before task b85, or one whose
    /// room model changed with a new scan).
    case roomOpened
    /// Still moved by the estimate's own snap, for the estimate only (`AirflowVentPlacement.fallbackMoves`).
    case estimateFallback
}

/// One vent moved into the room, as kept in vent-moves.json of the room. Facts for the owner and the
/// researchers, never shown on a user screen.
public struct VentMoveRecord: Codable, Equatable, Sendable {
    public var id: UUID
    public var recordedAt: Date
    public var hvacID: UUID
    public var ventType: HVACType
    public var source: VentMoveSource
    /// How its position had been found, from the vent's provenance.
    public var placementMethod: PlacementMethod
    public var detectionMethod: DetectionMethod
    public var from: CodableVector3
    public var to: CodableVector3
    public var distanceMeters: Double
    /// The surface it went onto: its own, judged by the way it faces.
    public var surface: VentMountSurface
    /// Which way it was outside: outsideWalls, aboveCeiling, belowFloor. Empty for an estimate fallback of a
    /// vent inside the room that faces into a surface close in front of it.
    public var outside: [VentOutsideSide]
    /// From where it was saved to the nearest part of that surface in the room model.
    public var surfaceDistanceMeters: Double
    /// True when the room model had that surface within `VentIntoRoomConstants.nearbySurfaceMeters`.
    public var surfaceNearby: Bool
    /// True when it faced away from the room and was turned to face into it.
    public var turnedToFaceRoom: Bool
    /// True for a move longer than `VentIntoRoomConstants.farMoveMeters`.
    public var far: Bool
    /// The app's build number (CFBundleVersion).
    public var appBuild: String
    /// Fix round 1: moved, or why it was left where it was saved (then `to` is `from` and the distance 0).
    public var outcome: VentMoveOutcome

    public init(move: VentIntoRoomMove, source: VentMoveSource, at date: Date, appBuild: String, id: UUID = UUID()) {
        self.id = id
        recordedAt = date
        hvacID = move.vent.id
        ventType = move.vent.type
        self.source = source
        placementMethod = move.vent.provenance.placementMethod
        detectionMethod = move.vent.detectionMethod
        from = CodableVector3(move.from)
        to = CodableVector3(move.to)
        distanceMeters = Double(move.distanceMeters)
        surface = move.surface
        outside = move.outside
        surfaceDistanceMeters = Double(move.surfaceDistanceMeters)
        surfaceNearby = move.isSurfaceNearby
        turnedToFaceRoom = move.turned
        far = move.isFar
        self.appBuild = appBuild
        outcome = move.outcome
    }

    /// The same move found again (the room opened on two screens, or the estimate worked out again): same
    /// vent, same source, same places to the millimeter.
    func isSameMove(as other: VentMoveRecord) -> Bool {
        hvacID == other.hvacID && source == other.source && outcome == other.outcome
            && simd_distance(from.simd, other.from.simd) < 0.001 && simd_distance(to.simd, other.to.simd) < 0.001
    }

    /// One line for the flight recorder.
    var recorderLine: String {
        func meters(_ value: Double) -> String { String(format: "%.3f", value) }
        func point(_ vector: CodableVector3) -> String { [vector.x, vector.y, vector.z].map { meters(Double($0)) }.joined(separator: ",") }
        let what = outcome == .moved ? "vent moved into room" : "vent outside room model left where saved reason=\(outcome.rawValue)"
        return "\(what) vent=\(hvacID.uuidString.prefix(8)) type=\(ventType.rawValue) source=\(source.rawValue)"
            + " placement=\(placementMethod.rawValue) surface=\(surface.rawValue) outside=\(outside.map(\.rawValue).joined(separator: "+"))"
            + " from=\(point(from)) to=\(point(to)) distance=\(meters(distanceMeters))m far=\(far ? "yes" : "no")"
            + " surfaceNearby=\(surfaceNearby ? "yes" : "no") turned=\(turnedToFaceRoom ? "yes" : "no") build=\(appBuild)"
    }
}

/// vent-moves.json in the room's folder: every vent moved into the room, oldest first. Only ever added to.
public struct VentMoveLog: Codable, Equatable, Sendable {
    public static let fileName = "vent-moves.json"
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var roomID: UUID
    public var records: [VentMoveRecord]

    public init(schemaVersion: Int = VentMoveLog.currentSchemaVersion, roomID: UUID, records: [VentMoveRecord] = []) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.records = records
    }

    /// The log with `new` added. A move found again on open, or by the estimate, is kept once.
    func appending(_ new: [VentMoveRecord]) -> VentMoveLog {
        var log = self
        for record in new {
            let keptOnce = record.source == .roomOpened || record.source == .estimateFallback
            if keptOnce, log.records.contains(where: { $0.isSameMove(as: record) }) { continue }
            log.records.append(record)
        }
        return log
    }
}

/// Where a room's vent-moves.json is kept. A separate protocol, so `ProjectStoring` and every store written
/// against it stay as they are.
public protocol VentMoveLogStoring: Sendable {
    /// An empty log when the room has none yet.
    func loadVentMoveLog(projectID: UUID, roomID: UUID) async throws -> VentMoveLog
    /// Adds to the end of the stored log in one step (`VentMoveLog.appending`).
    func appendVentMoves(_ records: [VentMoveRecord], projectID: UUID, roomID: UUID) async throws
}

public enum VentMoveLogStorage {
    /// The store's log support, nil for a store that has none (a test double).
    public static func logStore(for store: any ProjectStoring) -> (any VentMoveLogStoring)? {
        ProjectStoreUnwrapping.innermost(store) as? any VentMoveLogStoring
    }
}

extension ProjectStore: VentMoveLogStoring {
    public func loadVentMoveLog(projectID: UUID, roomID: UUID) async throws -> VentMoveLog {
        try readVentMoveLog(projectID: projectID, roomID: roomID)
    }

    public func appendVentMoves(_ records: [VentMoveRecord], projectID: UUID, roomID: UUID) async throws {
        guard !records.isEmpty else { return }
        // No await between the read and the write, so two appends on this actor never lose each other's records.
        let log = try readVentMoveLog(projectID: projectID, roomID: roomID).appending(records)
        let directory = try requireRoom(projectID: projectID, roomID: roomID)
        try files.writeAtomically(log, to: directory.appendingPathComponent(VentMoveLog.fileName))
        refreshManifest(projectID)
    }

    private func readVentMoveLog(projectID: UUID, roomID: UUID) throws -> VentMoveLog {
        try prepare()
        let directory = try requireRoom(projectID: projectID, roomID: roomID)
        let url = directory.appendingPathComponent(VentMoveLog.fileName)
        guard let log = try disk.readIfPresent(VentMoveLog.self, from: url) else { return VentMoveLog(roomID: roomID) }
        guard log.roomID == roomID else { throw PersistenceError.corruptFile(file: VentMoveLog.fileName) }
        guard log.schemaVersion <= VentMoveLog.currentSchemaVersion else {
            throw PersistenceError.unsupportedSchemaVersion(found: log.schemaVersion, file: VentMoveLog.fileName)
        }
        return log
    }
}
