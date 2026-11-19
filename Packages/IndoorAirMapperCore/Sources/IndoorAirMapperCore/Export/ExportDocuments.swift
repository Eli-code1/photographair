import Foundation

// Export shapes for project.json, room.json, airflow.json, and manifest.json. Split from
// ExportModels.swift (the annotation shapes) to keep each file to one responsibility.

public struct ExportRoomReference: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// Relative to the archive root, for example "rooms/room-214".
    public var folder: String
}

/// Root of the exported project.json.
public struct ExportProjectDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var site: String?
    public var investigator: String?
    public var date: Date
    public var notes: String?
    public var createdAt: Date
    public var updatedAt: Date
    /// Exported rooms in display order.
    public var rooms: [ExportRoomReference]

    init(_ project: Project, rooms: [ExportRoomReference]) {
        schemaVersion = SchemaVersion.current
        id = project.id
        name = project.name
        site = project.site
        investigator = project.investigator
        date = project.date
        notes = project.notes
        createdAt = project.createdAt
        updatedAt = project.updatedAt
        self.rooms = rooms
    }
}

/// Root of an exported room.json. Door, window, and HVAC states are user-entered observations.
public struct ExportRoomDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: UUID
    public var projectID: UUID
    public var name: String
    public var folder: String
    public var roomNumber: String?
    public var building: String?
    public var floor: String?
    public var approximateOccupancy: Int?
    public var activity: String?
    public var notes: String?
    public var doorState: OpeningState
    public var windowState: OpeningState
    public var hvacOperatingState: HVACOperatingState
    public var scanStatus: ScanStatus
    public var geometrySource: GeometrySource?
    public var scanCompletedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    /// Task b86a: something of the room was recorded while Send to the lab was off.
    public var recordedWhileSendingWasOff: Bool
    /// Task b86a: what the person chose for such a room: "notAskedYet", "keptOnThisIPad" or
    /// "sentToTheLab". Absent when the room wasn't recorded while off.
    public var labChoice: SyncOffRoomState?
    /// Task b109: where the iPad was when the room's last scan started. Absent when not recorded.
    public var location: RoomLocation?

    init(_ room: RoomRecord, folder: String, offState: SyncOffRoomState = .notRecordedWhileOff) {
        schemaVersion = SchemaVersion.current
        id = room.id
        projectID = room.projectID
        name = room.name
        self.folder = folder
        roomNumber = room.roomNumber
        building = room.building
        floor = room.floor
        approximateOccupancy = room.approximateOccupancy
        activity = room.activity
        notes = room.notes
        doorState = room.doorState
        windowState = room.windowState
        hvacOperatingState = room.hvacOperatingState
        scanStatus = room.scanStatus
        geometrySource = room.geometrySource
        scanCompletedAt = room.scanCompletedAt
        createdAt = room.createdAt
        updatedAt = room.updatedAt
        recordedWhileSendingWasOff = offState.recordedWhileOff
        labChoice = offState.recordedWhileOff ? offState : nil
        location = room.location
    }
}

/// Root of an exported airflow.json. Holds directions only: the estimator produces no speeds,
/// flow rates, or air changes, and none are ever written (spec §67). `estimate` is an explicit
/// null when no estimate was generated.
public struct ExportAirflowDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var coordinateUnits: String
    public var roomID: UUID
    public var settings: AirflowSettings
    public var estimate: AirflowEstimate?

    init(_ document: AirflowDocument) {
        // The file's own version: an older estimate is exported as it was saved (task 50).
        schemaVersion = document.schemaVersion
        coordinateUnits = CoordinateUnits.meters
        roomID = document.roomID
        settings = document.settings
        estimate = document.estimate
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, coordinateUnits, roomID, settings, estimate
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(coordinateUnits, forKey: .coordinateUnits)
        try container.encode(roomID, forKey: .roomID)
        try container.encode(settings, forKey: .settings)
        try container.encode(estimate, forKey: .estimate)
    }
}

public struct ExportManifestFile: Codable, Equatable, Sendable {
    /// Relative to the room folder.
    public var path: String
    public var bytes: Int
}

public struct ExportManifestRoom: Codable, Equatable, Sendable {
    public var roomID: UUID
    public var roomName: String
    public var folder: String
    public var files: [ExportManifestFile]
    public var hasUSDZ: Bool
    /// Null when the room has no geometry yet.
    public var geometrySource: GeometrySource?
    public var samplerCount: Int
    public var hvacCount: Int
    public var photoCount: Int
    /// Verdict of the check that the room model lines up with positions from the camera
    /// (scan-alignment.json). Null when the room has no such file.
    public var alignmentVerdict: ScanAlignmentVerdict?
    /// True when the verdict was suspect and the user continued anyway.
    public var alignmentUserOverride = false
    /// True when the check could not be made and the user continued.
    public var alignmentAcknowledgedUnchecked = false
    /// What the numbers of the scan are worth by the rule of the app that made the export.
    /// Never better than `alignmentVerdict`. Null when the room has no scan-alignment.json.
    public var alignmentVerdictByCurrentRule: ScanAlignmentVerdict?
    /// The version of the rule that gave `alignmentVerdict`. Null without the file.
    public var alignmentRuleVersion: Int?
    /// The version of the rule that gave `alignmentVerdictByCurrentRule`.
    public var alignmentCurrentRuleVersion = ScanAlignmentConstants.ruleVersion
    /// How much what the check found weighs by the rule of the app that made the export:
    /// small (the scan can be used as it is) or serious. Null when it found nothing, and
    /// without the file.
    public var alignmentFindingKind: ScanFindingKind?
    /// Task 53: the mapping status of world-map.arworldmap (`WorldMapRecord`), null when the
    /// room has no map or its world-map.json cannot be read.
    public var worldMapStatus: WorldMappingStatus?
    /// The size of world-map.arworldmap in bytes, null when the room has no map.
    public var worldMapBytes: Int?

    private enum CodingKeys: String, CodingKey {
        case roomID, roomName, folder, files, hasUSDZ, geometrySource, samplerCount, hvacCount, photoCount
        case alignmentVerdict, alignmentUserOverride, alignmentAcknowledgedUnchecked
        case alignmentVerdictByCurrentRule, alignmentRuleVersion, alignmentCurrentRuleVersion
        case alignmentFindingKind
        case worldMapStatus, worldMapBytes
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(roomID, forKey: .roomID)
        try container.encode(roomName, forKey: .roomName)
        try container.encode(folder, forKey: .folder)
        try container.encode(files, forKey: .files)
        try container.encode(hasUSDZ, forKey: .hasUSDZ)
        try container.encode(geometrySource, forKey: .geometrySource)
        try container.encode(samplerCount, forKey: .samplerCount)
        try container.encode(hvacCount, forKey: .hvacCount)
        try container.encode(photoCount, forKey: .photoCount)
        // Written also when null, so a reader sees that the room was not checked.
        try container.encode(alignmentVerdict, forKey: .alignmentVerdict)
        try container.encode(alignmentUserOverride, forKey: .alignmentUserOverride)
        try container.encode(alignmentAcknowledgedUnchecked, forKey: .alignmentAcknowledgedUnchecked)
        try container.encode(alignmentVerdictByCurrentRule, forKey: .alignmentVerdictByCurrentRule)
        try container.encode(alignmentRuleVersion, forKey: .alignmentRuleVersion)
        try container.encode(alignmentCurrentRuleVersion, forKey: .alignmentCurrentRuleVersion)
        try container.encode(alignmentFindingKind, forKey: .alignmentFindingKind)
        // Written also when null, so a reader sees that the room has no map.
        try container.encode(worldMapStatus, forKey: .worldMapStatus)
        try container.encode(worldMapBytes, forKey: .worldMapBytes)
    }
}

/// A room the project lists but whose data could not be found, so the export says what is absent
/// instead of dropping it without a trace.
public struct ExportSkippedRoom: Codable, Equatable, Sendable {
    public var roomID: UUID
    public var reason: String
}

/// Root of the exported manifest.json.
public struct ExportManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var appVersion: String
    public var exportedAt: Date
    public var projectID: UUID
    public var projectName: String
    public var coordinateUnits: String
    public var rooms: [ExportManifestRoom]
    public var skippedRooms: [ExportSkippedRoom]
    /// Task b102: "OntologyTerms.json", the lab's term map at the top of the ZIP. Left out without one.
    public var ontologyTerms: String?
    /// Task b102: the version of the lab's ontology the map was made from, "4.18.0".
    public var ontologyVersion: String?
}
