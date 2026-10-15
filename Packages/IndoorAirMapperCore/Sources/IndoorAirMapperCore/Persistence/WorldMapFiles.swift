import Foundation

/// What `ARFrame.worldMappingStatus` says, without ARKit types.
///
/// Apple: the status tells "whether the session currently has enough data to generate a useful"
/// world map. ARKit's own sample saves only at `mapped` or `extending`. This app saves the map
/// of every scan whatever the status (task 53), because a weak map can still find the room, and
/// no map cannot. The record says how good the map was.
public enum WorldMappingStatus: String, Codable, Sendable, CaseIterable, Comparable {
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

    /// A better map is one with a higher status.
    public static func < (lhs: WorldMappingStatus, rhs: WorldMappingStatus) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// Task 80: when a map is taken. The map of a scan is saved at the end of the scan, again while
/// a camera screen of the room shows and the status improves, and once more when the camera
/// screen closes, keeping the best one.
public enum WorldMapSaveMoment: String, Codable, Sendable, CaseIterable {
    case endOfScan
    case statusImproved
    case cameraScreenClosed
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

    /// Task 80: whether the map is taken again at `moment`. `kept` is the status of the map on
    /// disk, nil when its record is missing (it then counts as not available). A new scan always
    /// saves. While the camera screen shows, only a better status saves again. When the camera
    /// screen closes, a map as good as the kept one saves too: it has seen more of the room.
    public static func decision(at moment: WorldMapSaveMoment, kept: WorldMappingStatus?, now: WorldMappingStatus) -> WorldMapSaveDecision {
        let kept = kept ?? .notAvailable
        let saves: Bool
        switch moment {
        case .endOfScan:
            saves = true
        case .statusImproved:
            saves = now > kept
        case .cameraScreenClosed:
            saves = now >= kept && now != .notAvailable
        }
        return WorldMapSaveDecision(saves: saves, isGoodForComingBack: now.isGoodForComingBack)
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
    /// Task 80: when the kept map was taken. Files of earlier builds have only the map of the
    /// end of the scan.
    public var savedOn: WorldMapSaveMoment

    public init(
        schemaVersion: Int = SchemaVersion.current,
        roomID: UUID,
        savedAt: Date,
        mappingStatus: WorldMappingStatus,
        bytes: Int,
        anchorCount: Int,
        includesTheMarker: Bool,
        secondsToGetTheMap: Double,
        savedOn: WorldMapSaveMoment = .endOfScan
    ) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.savedAt = savedAt
        self.mappingStatus = mappingStatus
        self.bytes = bytes
        self.anchorCount = anchorCount
        self.includesTheMarker = includesTheMarker
        self.secondsToGetTheMap = secondsToGetTheMap
        self.savedOn = savedOn
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, roomID, savedAt, mappingStatus, bytes, anchorCount, includesTheMarker, secondsToGetTheMap, savedOn
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        roomID = try container.decode(UUID.self, forKey: .roomID)
        savedAt = try container.decode(Date.self, forKey: .savedAt)
        mappingStatus = try container.decode(WorldMappingStatus.self, forKey: .mappingStatus)
        bytes = try container.decode(Int.self, forKey: .bytes)
        anchorCount = try container.decode(Int.self, forKey: .anchorCount)
        includesTheMarker = try container.decode(Bool.self, forKey: .includesTheMarker)
        secondsToGetTheMap = try container.decode(Double.self, forKey: .secondsToGetTheMap)
        savedOn = try container.decodeIfPresent(WorldMapSaveMoment.self, forKey: .savedOn) ?? .endOfScan
    }

    public var isGoodForComingBack: Bool {
        mappingStatus.isGoodForComingBack
    }

    /// The one line of the flight recorder.
    public var recordLine: String {
        "world map saved: status=\(mappingStatus.rawValue) bytes=\(bytes) anchors=\(anchorCount) "
            + "marker=\(includesTheMarker) secondsToGetTheMap=\(String(format: "%.2f", secondsToGetTheMap)) savedOn=\(savedOn.rawValue)"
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
