import Foundation
import simd
import Synchronization

/// Task 129: level-points.json, the measured points of level surfaces of a room's scan (`LevelPoints`). The format is
/// agreed with the offline room checks (task 128):
/// `{"version":1,"savedAt":"<ISO date>","gridMeters":0.02,"points":[[x,y,z],...]}`, meters to the millimeter, written
/// without spaces: the points under 600 kB, and since task 142 the floor and ceiling parts under 200 kB more, so under
/// 800 kB in all. Only rooms scanned since task 129 have it. Since task 142 it also
/// holds the level parts of the floor and the ceiling (`parts`), which the vent list after the scan reads; nothing else
/// in the app reads it.
///
/// The numbers are the scan's frame, raw, like the positions of annotations.json (review 1 of task 129, important 2):
/// the frame of every position taken with the camera. room-geometry.json is the model's numbers. They are the same
/// unless scan-alignment.json has `scanFrameOffset`; then `ScanFrameOffset.modelFromScan` (a turn of `turnDegrees`
/// about the vertical axis, then the shift `shiftXMeters`, `shiftZMeters` on the floor plan) takes a point of this file
/// into the model's numbers. The green CO2 spot is drawn at the model's numbers in the scan's frame, so for the check
/// whether the green lies on the real top the raw points are the ones to compare, and the offset is part of the answer.
public struct LevelPointsFile: Equatable, Sendable {
    public static let currentVersion = 1
    public static var fileName: String { RoomArtifact.levelPoints.fileName }

    public var version: Int
    public var savedAt: Date
    /// The grid the points were taken on: 0.02, or the coarser one a room over the cap got (`LevelPointsTake.gridMeters`).
    /// Written after `savedAt` when known (task 128's review asked for it); a reader treats it as optional. Left out when
    /// only every n-th point was kept, since the points then lie farther apart than the grid.
    public var gridMeters: Float?
    public var points: [SIMD3<Float>]
    /// Task 142: the level parts of the floor and the ceiling (`RoomLevelParts`), for the vent search's room rules, in the
    /// same numbers as `points`. Written after `points` as `"partsGridMeters"`, `"floorParts"` and `"ceilingParts"` when
    /// the mesh had any; nil in files written before, which a reader of version 1 still reads as before.
    public var parts: RoomLevelParts?

    public init(version: Int = LevelPointsFile.currentVersion, savedAt: Date, gridMeters: Float? = nil, points: [SIMD3<Float>],
                parts: RoomLevelParts? = nil) {
        self.version = version
        self.savedAt = savedAt
        self.gridMeters = gridMeters
        self.points = points
        self.parts = parts
    }

    /// The key for `take`: its grid, or nil after only every n-th point was kept (review 3, minor 3): the points then lie
    /// farther apart than the grid, and a reader measures the spacing, as for a file written before the key.
    public static func gridMeters(of take: LevelPointsTake) -> Float? {
        take.keptEvery == 1 ? take.gridMeters : nil
    }

    /// The file's bytes. The date has whole seconds, as `JSONCoding` reads it.
    public func encoded() -> Data {
        let formatter = ISO8601DateFormatter()
        var text = "{\"version\":\(version),\"savedAt\":\"\(formatter.string(from: savedAt))\","
        if let gridMeters, gridMeters.isFinite, gridMeters > 0 {
            text += "\"gridMeters\":" + Self.millimeters(gridMeters) + ","
        }
        text += "\"points\":"
        let partCount = (parts?.floorPoints.count ?? 0) + (parts?.ceilingPoints.count ?? 0)
        text.reserveCapacity(text.utf8.count + (points.count + partCount) * 22 + 80)
        Self.append(points, to: &text)
        if let parts, !parts.isEmpty, parts.gridMeters.isFinite, parts.gridMeters > 0 {
            text += ",\"partsGridMeters\":" + Self.millimeters(parts.gridMeters) + ",\"floorParts\":"
            Self.append(parts.floorPoints, to: &text)
            text += ",\"ceilingParts\":"
            Self.append(parts.ceilingPoints, to: &text)
        }
        text += "}"
        return Data(text.utf8)
    }

    private static func append(_ points: [SIMD3<Float>], to text: inout String) {
        text += "["
        for (index, point) in points.enumerated() {
            if index > 0 { text += "," }
            text += "[" + millimeters(point.x) + "," + millimeters(point.y) + "," + millimeters(point.z) + "]"
        }
        text += "]"
    }

    /// The line review of 2026-12-16: no room reaches this far from the scan's origin, and no grid is this coarse. A
    /// damaged file with a larger number is refused, since writing it again would overflow the millimeters.
    static let farthestMeters: Double = 10_000

    /// Reads a file of any version; a reader that needs version 1 checks `version`. Throws for anything that is not
    /// a list of three numbers per point, or that has a number past `farthestMeters`.
    public static func decode(from data: Data) throws -> LevelPointsFile {
        let stored = try JSONCoding.decoder().decode(Stored.self, from: data)
        func damaged(_ words: String) -> DecodingError {
            DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: words))
        }
        func inReach(_ number: Double) -> Bool { number.isFinite && abs(number) <= farthestMeters }
        func read(_ list: [[Double]]) throws -> [SIMD3<Float>] {
            try list.map { numbers -> SIMD3<Float> in
                guard numbers.count == 3, numbers.allSatisfy(inReach) else { throw damaged("a point is not three numbers in reach") }
                return SIMD3(Float(numbers[0]), Float(numbers[1]), Float(numbers[2]))
            }
        }
        for grid in [stored.gridMeters, stored.partsGridMeters].compactMap({ $0 }) where grid.isFinite && !inReach(grid) {
            throw damaged("a grid no room has")
        }
        var parts: RoomLevelParts?
        if let grid = stored.partsGridMeters, grid.isFinite, grid > 0 {
            parts = RoomLevelParts(gridMeters: Float(grid), floorPoints: try read(stored.floorParts ?? []), ceilingPoints: try read(stored.ceilingParts ?? []))
        }
        return LevelPointsFile(version: stored.version, savedAt: stored.savedAt, gridMeters: stored.gridMeters.map(Float.init),
                               points: try read(stored.points), parts: parts)
    }

    private struct Stored: Decodable {
        var version: Int
        var savedAt: Date
        var gridMeters: Double?
        var points: [[Double]]
        var partsGridMeters: Double?
        var floorParts: [[Double]]?
        var ceilingParts: [[Double]]?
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
    /// Review 1, important 1, and review 2: a correction moved the frame, the floor was shifted, or a position check
    /// that passed since the scan found the floor or the walls off, or couldn't tell (`PassedChecksSinceTheScan`).
    /// The session's mesh can then mix anchors built before and after, so no one shift repairs it, and the file of
    /// the scan's end stays.
    case frameMovedSinceTheScan
    /// The session has no mesh anchors.
    case noMesh
    /// The room model has no floor and no wall, so there is no height to measure from.
    case noFloor
    /// The mesh has no level surface 0.3 to 1.6 m above the floor inside the room, and (task 142) no floor or ceiling part.
    case noLevelSurface
    /// The file of this scan already holds more points.
    case fewerThanSaved
    /// A new scan of a room began while the points were worked out.
    case scanMovedOn
}

/// Review 2 of task 129, important 1: what the position checks that passed since the scan measured, the worst of
/// each. A check passes after any moment the frame was unverified (the screen locked, Control Center, a system
/// question, tracking lost for a while), so a passed check alone says nothing moved or something did. It left the
/// frame as the scan's own when it judged the floor within `TrueFloorShift.smallestOfTheMedianMeters` (1.5 cm) of the
/// scan's and its estimate found the walls within the estimator's own "not needed" limits (2 cm, 0.3 degrees). A check
/// that didn't judge the floor, or had no estimate (it couldn't tell), counts as moved; so does one whose estimate is
/// still being worked out. Kept by `ARSessionManager` from the scan on, cleared where `hasPassedPositionCheck` is.
public struct PassedChecksSinceTheScan: Equatable, Sendable {
    public static let largestFloorChangeMeters = TrueFloorShift.smallestOfTheMedianMeters
    public static let largestShiftMeters = Double(FrameCorrectionConstants.smallestShiftMeters)
    public static let largestTurnDegrees = Double(FrameCorrectionConstants.smallestTurnDegrees)

    public private(set) var count = 0
    /// The largest of each over the checks that measured it, nil before any did.
    public private(set) var largestFloorChangeMeters: Double?
    public private(set) var largestShiftMeters: Double?
    public private(set) var largestTurnDegrees: Double?
    public private(set) var withoutAFloor = 0
    public private(set) var withoutAnEstimate = 0
    /// Checks that passed and whose estimate hasn't come in yet (it is worked out off the main thread after the check).
    public private(set) var awaitingAnEstimate = 0

    public init() {}

    /// A check passed. `floorChangeMeters` is how far it found the floor from the scan's, nil when it didn't judge it.
    public mutating func passed(floorChangeMeters: Double?) {
        count += 1
        awaitingAnEstimate += 1
        if let change = floorChangeMeters, change.isFinite {
            largestFloorChangeMeters = max(largestFloorChangeMeters ?? 0, abs(change))
        } else {
            withoutAFloor += 1
        }
    }

    /// The estimate of the check that passed last came in. Nil, or one that couldn't tell, counts as none. Review 3,
    /// important 1, and review 4: so does one whose turn wasn't measured well enough: from the fit with the turn held at
    /// 0, a correction with the turn left out, or a "not needed" or correction of the free fit whose turn error is
    /// unknown or over 0.15 degrees (`FrameCorrectionEstimateWithTheTurn.turnIsKnown`). Such a check found the shift small
    /// and could not tell the turn, and a turn of 0.8 degrees is 6 cm 4 m away.
    public mutating func measured(_ measurement: FrameCorrectionEstimateWithTheTurn?) {
        guard awaitingAnEstimate > 0 else { return }
        awaitingAnEstimate -= 1
        guard let measurement, measurement.turnIsKnown else {
            withoutAnEstimate += 1
            return
        }
        switch measurement.estimate {
        case .notNeeded:
            largestShiftMeters = max(largestShiftMeters ?? 0, 0)
            largestTurnDegrees = max(largestTurnDegrees ?? 0, 0)
        case .correction(let found) where found.turnLeftOut:
            withoutAnEstimate += 1
        case .correction(let found):
            largestShiftMeters = max(largestShiftMeters ?? 0, Double(abs(found.movedMeters)))
            largestTurnDegrees = max(largestTurnDegrees ?? 0, Double(abs(found.yawDegrees)))
        case .cannotTell:
            withoutAnEstimate += 1
        }
    }

    /// True when no check passed, or every one found the floor and the walls where the scan left them.
    public var leftTheFrameAsTheScans: Bool {
        guard count > 0 else { return true }
        return withoutAFloor == 0 && withoutAnEstimate == 0 && awaitingAnEstimate == 0
            && (largestFloorChangeMeters ?? 0) <= Self.largestFloorChangeMeters
            && (largestShiftMeters ?? 0) < Self.largestShiftMeters
            && (largestTurnDegrees ?? 0) < Self.largestTurnDegrees
    }

    var recordWords: String {
        func number(_ value: Double?, _ format: String) -> String { value.map { String(format: format, $0) } ?? "none" }
        return "checks=\(count) floorChange=\(number(largestFloorChangeMeters, "%.3f")) checkShift=\(number(largestShiftMeters, "%.3f")) "
            + "checkTurn=\(number(largestTurnDegrees, "%.2f")) withoutFloor=\(withoutAFloor) withoutEstimate=\(withoutAnEstimate) "
            + "awaiting=\(awaitingAnEstimate)"
    }
}

/// What happened to the session's numbers since the scan, as the session manager knows it.
public struct LevelPointsFrameSinceTheScan: Equatable, Sendable {
    /// The position checks that passed since the scan.
    public var checks: PassedChecksSinceTheScan
    /// `ARSessionManager.trueFloorShiftMeters`: what is drawn is moved by this since checks found the floor off.
    public var floorShiftMeters: Double
    /// Corrections that put the frame back (`frameCorrections`), and whether one is in force.
    public var correctionsApplied: Int
    public var correctionInForce: Bool

    public init(checks: PassedChecksSinceTheScan = PassedChecksSinceTheScan(), floorShiftMeters: Double = 0, correctionsApplied: Int = 0,
                correctionInForce: Bool = false) {
        self.checks = checks
        self.floorShiftMeters = floorShiftMeters
        self.correctionsApplied = correctionsApplied
        self.correctionInForce = correctionInForce
    }

    /// True when the session's numbers are still the scan's own: no correction, no floor shift, and every check that
    /// passed since found the frame where the scan left it. The marker putting the origin back onto the scan's origin
    /// (after every run of the session, the end of the scan's own one among them) keeps the scan's frame and the
    /// anchors with it, so it doesn't count.
    public var isTheScansOwn: Bool {
        correctionsApplied == 0 && !correctionInForce && floorShiftMeters == 0 && checks.leftTheFrameAsTheScans
    }

    var recordWords: String {
        checks.recordWords + " floorShift=\(String(format: "%.3f", floorShiftMeters)) corrections=\(correctionsApplied) "
            + "correctionInForce=\(correctionInForce)"
    }
}

public enum LevelPointsSaveRule {
    /// Before the mesh is read: only the session of the scan, with its place held, its numbers untouched since the
    /// scan, and a mesh.
    public static func skipBeforeReading(session: WorldMapSessionKind, frameHeld: Bool, frame: LevelPointsFrameSinceTheScan,
                                         meshAnchorCount: Int) -> LevelPointsSkipReason? {
        if session == .comeBack { return .comeBackKeepsTheScanPoints }
        if !frameHeld { return .positionNotHeld }
        if !frame.isTheScansOwn { return .frameMovedSinceTheScan }
        if meshAnchorCount == 0 { return .noMesh }
        return nil
    }

    /// After the points were worked out: a file with none is not written, and a later take replaces the file of the
    /// same scan only with at least as many points (the newer mesh wins a tie). Task 142, fix round 1 (review 1, M2): the
    /// floor and ceiling parts count too: a take with parts and no points is written, and a later take with fewer
    /// points but more parts is written (`LevelPointsSaving` then keeps the saved points with the newer parts). Fix round
    /// 2 (review 2, M-b): the parts are compared by the area they cover (`RoomLevelParts.squareMeters`), since a fuller
    /// mesh can be taken on a coarser grid with fewer points.
    public static func skipAfterTaking(pointCount: Int, partSquareMeters: Double = 0, savedPointCount: Int?, savedPartSquareMeters: Double = 0) -> LevelPointsSkipReason? {
        if pointCount == 0, partSquareMeters <= 0 { return .noLevelSurface }
        if let saved = savedPointCount, pointCount < saved, partSquareMeters <= savedPartSquareMeters { return .fewerThanSaved }
        return nil
    }

    /// The line before the mesh was read: `frame` says what moved for `frameMovedSinceTheScan`.
    public static func skipLine(_ reason: LevelPointsSkipReason, moment: LevelPointsSaveMoment, meshAnchorCount: Int,
                                frame: LevelPointsFrameSinceTheScan) -> String {
        var line = "scan level points not saved: reason=\(reason.rawValue) moment=\(moment.rawValue) meshAnchors=\(meshAnchorCount)"
        if reason == .frameMovedSinceTheScan { line += " " + frame.recordWords }
        return line
    }

    /// The line after the mesh was copied: what the copy cost the main thread is always in it.
    public static func skipLine(_ reason: LevelPointsSkipReason, moment: LevelPointsSaveMoment, meshAnchorCount: Int,
                                mainThreadMilliseconds: Int, count: Int? = nil, saved: Int? = nil) -> String {
        var line = "scan level points not saved: reason=\(reason.rawValue) moment=\(moment.rawValue) meshAnchors=\(meshAnchorCount) "
            + "mainMs=\(mainThreadMilliseconds)"
        if let count { line += " count=\(count)" }
        if let saved { line += " saved=\(saved)" }
        return line
    }

    public static func savedLine(count: Int, bytes: Int, milliseconds: Int, mainThreadMilliseconds: Int, moment: LevelPointsSaveMoment,
                                 take: LevelPointsTake, floorIsTheScans: Bool, meshAnchorCount: Int) -> String {
        "scan level points saved count=\(count) bytes=\(bytes) ms=\(milliseconds) mainMs=\(mainThreadMilliseconds) "
            + "moment=\(moment.rawValue) grid=\(String(format: "%.2f", take.gridMeters)) keptEvery=\(take.keptEvery) "
            + "floor=\(floorIsTheScans ? "scan" : "model") outside=\(take.outsideRoomCount) meshAnchors=\(meshAnchorCount) "
            + "faces=\(take.faceCount) levelFaces=\(take.levelFaceCount)"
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

    /// Nil when the room has no file or it can't be read. For the offline checks, the save rule, and (task 142) the vent
    /// list's level parts.
    public static func read(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> LevelPointsFile? {
        guard let data = await store.loadArtifact(.levelPoints, projectID: projectID, roomID: roomID) else { return nil }
        return try? LevelPointsFile.decode(from: data)
    }

    /// Task 142: the room's floor and ceiling parts for the vent rules, nil without them.
    public static func readParts(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> RoomLevelParts? {
        await read(store: store, projectID: projectID, roomID: roomID)?.parts
    }
}

/// Review 1, minor 5: one writer per room. The takes of a room run one after another, in the order they were handed
/// in, so the read of the saved file, the comparison, the check and the write of one take are never split by another.
/// Hand them in from one actor (the app's main actor) so that order is the order of the takes.
public final class LevelPointsWriter: Sendable {
    public static let shared = LevelPointsWriter()

    private let lastJobs = Mutex<[UUID: Task<Void, Never>]>([:])

    public init() {}

    /// Runs `job` in the background after every job handed in before it for `roomID`.
    @discardableResult
    public func submit(roomID: UUID, _ job: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        lastJobs.withLock { jobs in
            let before = jobs[roomID]
            let task = Task.detached(priority: .utility) {
                await before?.value
                await job()
            }
            jobs[roomID] = task
            return task
        }
    }
}

/// Everything after the app copied the mesh out of ARKit, off the main thread: the room's floor and walls, the points,
/// the file's bytes, then the saved file, the rule, the check and the write. Returns the one line for the flight
/// recorder. Run it through `LevelPointsWriter` so two takes of a room never interleave.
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
        let mainMs = Int((mainThreadSeconds * 1000).rounded())
        func skip(_ reason: LevelPointsSkipReason, count: Int? = nil, saved: Int? = nil) -> String {
            LevelPointsSaveRule.skipLine(reason, moment: moment, meshAnchorCount: meshAnchorCount, mainThreadMilliseconds: mainMs,
                                         count: count, saved: saved)
        }
        let scan = await store.loadScanAlignment(projectID: projectID, roomID: roomID)
        // Task 133: the one place that keeps the saved model on purpose. `LevelPointsRoom` moves the points (in the
        // scan's numbers) into the model's with `scanFrameOffset` itself; the model moved into the scan's frame here
        // would move them twice.
        guard let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID),
              let room = LevelPointsRoom(geometry: geometry, scan: scan) else {
            return skip(.noFloor)
        }
        let take = LevelPoints.take(from: meshes, room: room)
        // Task 142: the level parts of the floor and the ceiling, for the vent search's room rules.
        let parts = RoomLevelParts.take(from: meshes, room: room)
        let partArea = parts?.squareMeters ?? 0
        if let reason = LevelPointsSaveRule.skipAfterTaking(pointCount: take.points.count, partSquareMeters: partArea, savedPointCount: nil) {
            return skip(reason)
        }
        let savedFile = await LevelPointsFiles.read(store: store, projectID: projectID, roomID: roomID)
        let saved = savedFile?.points.count
        let savedPartArea = savedFile?.parts?.squareMeters ?? 0
        if let reason = LevelPointsSaveRule.skipAfterTaking(pointCount: take.points.count, partSquareMeters: partArea, savedPointCount: saved,
                                                            savedPartSquareMeters: savedPartArea) {
            return skip(reason, count: take.points.count, saved: saved)
        }
        // Fix round 1 (review 1, M2): each list from the take with more of it. Both takes are of this scan's session and
        // frame, so the saved points and the newer parts (or the other way round) belong together.
        var file = LevelPointsFile(savedAt: date, gridMeters: LevelPointsFile.gridMeters(of: take), points: take.points, parts: parts)
        if let savedFile {
            if take.points.count < savedFile.points.count {
                file.points = savedFile.points
                file.gridMeters = savedFile.gridMeters
            }
            if partArea < savedPartArea { file.parts = savedFile.parts }
        }
        let data = file.encoded()
        guard await stillCurrent() else { return skip(.scanMovedOn) }
        let before = await store.loadArtifact(.levelPoints, projectID: projectID, roomID: roomID)
        do {
            try await store.saveArtifact(data, kind: .levelPoints, projectID: projectID, roomID: roomID)
        } catch {
            return "scan level points could not be saved moment=\(moment.rawValue) mainMs=\(mainMs): \(String(describing: error).prefix(200))"
        }
        // A new scan of the room can begin between the check above and the write. The file is then put back as it
        // was, so this scan's points never land on the new one. A later save of the room waits for this job
        // (`LevelPointsWriter`), so nothing newer is overwritten here.
        guard await stillCurrent() else {
            if let before {
                try? await store.saveArtifact(before, kind: .levelPoints, projectID: projectID, roomID: roomID)
            } else {
                try? await store.deleteArtifact(.levelPoints, projectID: projectID, roomID: roomID)
            }
            return skip(.scanMovedOn)
        }
        let elapsed = clock.now - started
        let ownSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return LevelPointsSaveRule.savedLine(
            count: file.points.count, bytes: data.count, milliseconds: Int(((ownSeconds + mainThreadSeconds) * 1000).rounded()),
            mainThreadMilliseconds: mainMs, moment: moment, take: take, floorIsTheScans: room.floorIsTheScans,
            meshAnchorCount: meshAnchorCount
        )
    }
}
