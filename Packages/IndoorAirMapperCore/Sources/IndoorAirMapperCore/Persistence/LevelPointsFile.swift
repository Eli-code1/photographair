import Foundation
import simd

/// Task 129: level-points.json, the measured points of level surfaces of a room's scan (`LevelPoints`), in the scan's
/// numbers like room-geometry.json. The format is agreed with the offline room checks (task 128):
/// `{"version":1,"savedAt":"<ISO date>","points":[[x,y,z],...]}`, meters to the millimeter, written without spaces so a
/// room's file stays a few hundred kB. Only rooms scanned since task 129 have it; nothing in the app reads it.
public struct LevelPointsFile: Equatable, Sendable {
    public static let currentVersion = 1
    public static var fileName: String { RoomArtifact.levelPoints.fileName }

    public var version: Int
    public var savedAt: Date
    public var points: [SIMD3<Float>]

    public init(version: Int = LevelPointsFile.currentVersion, savedAt: Date, points: [SIMD3<Float>]) {
        self.version = version
        self.savedAt = savedAt
        self.points = points
    }

    /// The file's bytes. The date has whole seconds, as `JSONCoding` reads it.
    public func encoded() -> Data {
        let formatter = ISO8601DateFormatter()
        var text = "{\"version\":\(version),\"savedAt\":\"\(formatter.string(from: savedAt))\",\"points\":["
        text.reserveCapacity(text.utf8.count + points.count * 22 + 2)
        for (index, point) in points.enumerated() {
            if index > 0 { text += "," }
            text += "[" + Self.millimeters(point.x) + "," + Self.millimeters(point.y) + "," + Self.millimeters(point.z) + "]"
        }
        text += "]}"
        return Data(text.utf8)
    }

    /// Reads a file of any version; a reader that needs version 1 checks `version`. Throws for anything that is not
    /// a list of three numbers per point.
    public static func decode(from data: Data) throws -> LevelPointsFile {
        let stored = try JSONCoding.decoder().decode(Stored.self, from: data)
        let points = try stored.points.map { numbers -> SIMD3<Float> in
            guard numbers.count == 3, numbers.allSatisfy(\.isFinite) else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "a point is not three numbers"))
            }
            return SIMD3(Float(numbers[0]), Float(numbers[1]), Float(numbers[2]))
        }
        return LevelPointsFile(version: stored.version, savedAt: stored.savedAt, points: points)
    }

    private struct Stored: Decodable {
        var version: Int
        var savedAt: Date
        var points: [[Double]]
    }

    /// Meters with at most three decimals and no trailing zeros: 1.235, -0.45, 2, 0.
    static func millimeters(_ value: Float) -> String {
        let total = Int((Double(value) * 1000).rounded())
        guard total != 0 else { return "0" }
        let size = abs(total)
        let whole = String(size / 1000)
        var fraction = String(size % 1000)
        let sign = total < 0 ? "-" : ""
        guard fraction != "0" else { return sign + whole }
        fraction = String(repeating: "0", count: 3 - fraction.count) + fraction
        while fraction.hasSuffix("0") { fraction.removeLast() }
        return sign + whole + "." + fraction
    }
}

/// When the points are taken: right after the scan is saved, and once more when the camera screen of the scan's session
/// closes (the completion screen, or the annotation screen opened from it), when the person has looked around more.
/// RoomPlan's own configuration makes no mesh during the capture (task 10's device logs: no mesh anchors before the
/// annotation configuration runs), so at the end of the scan the mesh is only what the camera saw since then.
public enum LevelPointsSaveMoment: String, Sendable, CaseIterable {
    case endOfScan
    case cameraScreenClosed
}

/// Why no file was written. Words for the flight recorder only.
public enum LevelPointsSkipReason: String, Sendable, CaseIterable {
    /// A later visit's mesh is in the frame its map gave, which can be off; only the scan's session writes the points.
    case comeBackKeepsTheScanPoints
    /// The place is not held right now, so the mesh may not be in the scan's frame.
    case positionNotHeld
    /// The session has no mesh anchors.
    case noMesh
    /// The room model has no floor and no wall, so there is no height to measure from.
    case noFloor
    /// The mesh has no level surface 0.3 to 1.6 m above the floor.
    case noLevelSurface
    /// The file of this scan already holds more points.
    case fewerThanSaved
    /// A new scan or a come back began while the points were worked out.
    case scanMovedOn
}

public enum LevelPointsSaveRule {
    /// Before the mesh is read: only the session of the scan, with its place held, and with a mesh.
    public static func skipBeforeReading(session: WorldMapSessionKind, frameHeld: Bool, meshAnchorCount: Int) -> LevelPointsSkipReason? {
        if session == .comeBack { return .comeBackKeepsTheScanPoints }
        if !frameHeld { return .positionNotHeld }
        if meshAnchorCount == 0 { return .noMesh }
        return nil
    }

    /// After the points were worked out: a file with none is not written, and a later take replaces the file of the
    /// same scan only with at least as many points (the newer mesh wins a tie).
    public static func skipAfterTaking(pointCount: Int, savedPointCount: Int?) -> LevelPointsSkipReason? {
        if pointCount == 0 { return .noLevelSurface }
        if let saved = savedPointCount, pointCount < saved { return .fewerThanSaved }
        return nil
    }

    public static func skipLine(_ reason: LevelPointsSkipReason, moment: LevelPointsSaveMoment, meshAnchorCount: Int,
                                count: Int? = nil, saved: Int? = nil) -> String {
        var line = "scan level points not saved: reason=\(reason.rawValue) moment=\(moment.rawValue) meshAnchors=\(meshAnchorCount)"
        if let count { line += " count=\(count)" }
        if let saved { line += " saved=\(saved)" }
        return line
    }

    public static func savedLine(count: Int, bytes: Int, milliseconds: Int, mainThreadMilliseconds: Int, moment: LevelPointsSaveMoment,
                                 gridMeters: Float, meshAnchorCount: Int, faceCount: Int, levelFaceCount: Int) -> String {
        "scan level points saved count=\(count) bytes=\(bytes) ms=\(milliseconds) mainMs=\(mainThreadMilliseconds) "
            + "moment=\(moment.rawValue) grid=\(String(format: "%.2f", gridMeters)) meshAnchors=\(meshAnchorCount) "
            + "faces=\(faceCount) levelFaces=\(levelFaceCount)"
    }
}

/// Reading and writing level-points.json through the store.
public enum LevelPointsFiles {
    /// Returns the size written.
    @discardableResult
    public static func save(_ file: LevelPointsFile, store: any ProjectStoring, projectID: UUID, roomID: UUID) async throws -> Int {
        let data = file.encoded()
        try await store.saveArtifact(data, kind: .levelPoints, projectID: projectID, roomID: roomID)
        return data.count
    }

    /// Nil when the room has no file or it can't be read. For the offline checks and the save rule; no screen reads it.
    public static func read(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> LevelPointsFile? {
        guard let data = await store.loadArtifact(.levelPoints, projectID: projectID, roomID: roomID) else { return nil }
        return try? LevelPointsFile.decode(from: data)
    }
}

/// Everything after the app copied the mesh out of ARKit, off the main actor: the room's floor, the points, the rule,
/// the file. Returns the one line for the flight recorder.
public enum LevelPointsSaving {
    /// Not isolated to an actor, so it runs off the main thread.
    public static func save(
        _ meshes: [LevelPointsMesh],
        meshAnchorCount: Int,
        moment: LevelPointsSaveMoment,
        store: any ProjectStoring,
        projectID: UUID,
        roomID: UUID,
        at date: Date,
        mainThreadSeconds: Double,
        stillCurrent: @Sendable () async -> Bool
    ) async -> String {
        let clock = ContinuousClock()
        let started = clock.now
        func skip(_ reason: LevelPointsSkipReason, count: Int? = nil, saved: Int? = nil) -> String {
            LevelPointsSaveRule.skipLine(reason, moment: moment, meshAnchorCount: meshAnchorCount, count: count, saved: saved)
        }
        guard let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID), let floorY = geometry.floorY else {
            return skip(.noFloor)
        }
        let take = LevelPoints.take(from: meshes, floorY: floorY)
        let saved = await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)?.points.count
        if let reason = LevelPointsSaveRule.skipAfterTaking(pointCount: take.points.count, savedPointCount: saved) {
            return reason == .fewerThanSaved ? skip(reason, count: take.points.count, saved: saved) : skip(reason)
        }
        guard await stillCurrent() else { return skip(.scanMovedOn) }
        let bytes: Int
        do {
            bytes = try await LevelPointsFiles.save(LevelPointsFile(savedAt: date, points: take.points), store: store, projectID: projectID, roomID: roomID)
        } catch {
            return "scan level points could not be saved moment=\(moment.rawValue): \(String(describing: error).prefix(200))"
        }
        let elapsed = clock.now - started
        let ownSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return LevelPointsSaveRule.savedLine(
            count: take.points.count, bytes: bytes, milliseconds: Int(((ownSeconds + mainThreadSeconds) * 1000).rounded()),
            mainThreadMilliseconds: Int((mainThreadSeconds * 1000).rounded()), moment: moment, gridMeters: take.gridMeters,
            meshAnchorCount: meshAnchorCount, faceCount: take.faceCount, levelFaceCount: take.levelFaceCount
        )
    }
}
