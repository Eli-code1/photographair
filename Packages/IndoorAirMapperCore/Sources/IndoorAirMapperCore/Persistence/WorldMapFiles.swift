import Foundation

/// What `ARFrame.worldMappingStatus` says, without ARKit types.
///
/// Apple: the status tells "whether the session currently has enough data to generate a useful"
/// world map. ARKit's own sample saves only at `mapped` or `extending`. This app saves the map
/// of every scan whatever the status (task 53), because a weak map can still find the room, and
/// no map cannot. The record says how good the map was.
public enum WorldMappingStatus: String, Codable, Sendable, CaseIterable {
    case notAvailable, limited, extending, mapped

    /// Worst first, so the last frames of a scan are judged by their weakest one.
    private var rank: Int {
        switch self {
        case .notAvailable: return 0
        case .limited: return 1
        case .extending: return 2
        case .mapped: return 3
        }
    }

    public var isGoodForComingBack: Bool {
        self == .mapped || self == .extending
    }

    /// The weakest of `statuses`, `notAvailable` when there is none.
    public static func worst(of statuses: [WorldMappingStatus]) -> WorldMappingStatus {
        statuses.min { $0.rank < $1.rank } ?? .notAvailable
    }
}

/// Whether the map of a scan is saved, and what is said about it.
public struct WorldMapSaveDecision: Equatable, Sendable {
    /// Always true: a scan never goes without its map. The status is written next to it.
    public var saves: Bool
    public var isGoodForComingBack: Bool
}

public enum WorldMapSaveRule {
    public static func decision(for status: WorldMappingStatus) -> WorldMapSaveDecision {
        WorldMapSaveDecision(saves: true, isGoodForComingBack: status.isGoodForComingBack)
    }
}

/// world-map.json: what is known about world-map.arworldmap of the same room. The map itself is
/// an archive of ARKit's `ARWorldMap` and only ARKit can read it.
public struct WorldMapRecord: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var roomID: UUID
    public var savedAt: Date
    /// The weakest mapping status of the last frames before the map was taken.
    public var mappingStatus: WorldMappingStatus
    public var bytes: Int
    public var anchorCount: Int
    /// True when the marker anchor on the origin of the scan is in the map. Without it a later
    /// visit cannot put positions into the frame of the scan.
    public var includesTheMarker: Bool
    public var secondsToGetTheMap: Double

    public init(
        schemaVersion: Int = SchemaVersion.current,
        roomID: UUID,
        savedAt: Date,
        mappingStatus: WorldMappingStatus,
        bytes: Int,
        anchorCount: Int,
        includesTheMarker: Bool,
        secondsToGetTheMap: Double
    ) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.savedAt = savedAt
        self.mappingStatus = mappingStatus
        self.bytes = bytes
        self.anchorCount = anchorCount
        self.includesTheMarker = includesTheMarker
        self.secondsToGetTheMap = secondsToGetTheMap
    }

    public var isGoodForComingBack: Bool {
        mappingStatus.isGoodForComingBack
    }

    /// The one line of the flight recorder.
    public var recordLine: String {
        "world map saved: status=\(mappingStatus.rawValue) bytes=\(bytes) anchors=\(anchorCount) "
            + "marker=\(includesTheMarker) secondsToGetTheMap=\(String(format: "%.2f", secondsToGetTheMap))"
    }
}

/// The saved world map of a room on disk.
public struct WorldMapOnDisk: Equatable, Sendable {
    public var mapURL: URL
    /// Nil when world-map.json is missing, cannot be read, or belongs to another room.
    public var record: WorldMapRecord?
}

public enum WorldMapFiles {
    /// Nil for a room without world-map.arworldmap: every room scanned before task 53, and
    /// every room of a store without files.
    public static func read(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> WorldMapOnDisk? {
        guard let mapURL = await store.artifactURL(.worldMap, projectID: projectID, roomID: roomID) else { return nil }
        var record: WorldMapRecord?
        if let url = await store.artifactURL(.worldMapRecord, projectID: projectID, roomID: roomID),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONCoding.decoder().decode(WorldMapRecord.self, from: data),
           decoded.roomID == roomID {
            record = decoded
        }
        return WorldMapOnDisk(mapURL: mapURL, record: record)
    }

    /// The map first, then its record: a record never describes a map that is not there.
    public static func save(mapData: Data, record: WorldMapRecord, store: any ProjectStoring, projectID: UUID) async throws {
        try await store.saveArtifact(mapData, kind: .worldMap, projectID: projectID, roomID: record.roomID)
        try await store.saveArtifact(try JSONCoding.encoder().encode(record), kind: .worldMapRecord, projectID: projectID, roomID: record.roomID)
    }
}
