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

/// When a map is taken. The map is saved at the end of a scan, and again in that same session
/// while a camera screen of the room shows, when the status improves and when the screen closes.
/// A come back never saves (see `WorldMapSaveRule`).
public enum WorldMapSaveMoment: String, Codable, Sendable, CaseIterable {
    case endOfScan
    case statusImproved
    case cameraScreenClosed
}

/// Which kind of session of the room a map comes from.
public enum WorldMapSessionKind: String, Codable, Sendable, CaseIterable {
    /// The session that made the scan, from the start of the capture until it ends.
    case scan
    /// A session that was started from the saved map of the room.
    case comeBack
}

/// Why a map was not saved. The words go into the flight recorder, never on a screen.
public enum WorldMapSkipReason: String, Sendable, CaseIterable {
    /// A come back never replaces the map of the scan, whatever its position check says.
    case comeBackKeepsTheScanMap
    /// In the session of the scan, after the scan: the position is not confirmed right now.
    case positionNotHeld
    /// In the session of the scan, after the scan: this map is not better than the kept one.
    case notBetterThanKeptMap
    /// The camera does not run, a capture runs, or the room was not found yet.
    case sessionNotReady
}

/// Whether the map of a scan is saved, and what is said about it.
public struct WorldMapSaveDecision: Equatable, Sendable {
    public var saves: Bool
    public var isGoodForComingBack: Bool
    /// Nil when the map is saved.
    public var skipReason: WorldMapSkipReason?
}

public enum WorldMapSaveRule {
    public static func decision(for status: WorldMappingStatus) -> WorldMapSaveDecision {
        WorldMapSaveDecision(saves: true, isGoodForComingBack: status.isGoodForComingBack, skipReason: nil)
    }

    /// Whether the map is taken at `moment`. Only the session of the scan writes the map, and
    /// a new scan always replaces it. A come back never does, whatever its position check says:
    /// its map can carry a position that was off, and it would be the only copy. After the end
    /// of the scan, its session saves again only while the position is confirmed, and only a
    /// better status, or at the close of the screen one that is as good. `kept` is the status of
    /// the map on disk, nil when its record is missing (it then counts as not available).
    public static func decision(
        at moment: WorldMapSaveMoment,
        session: WorldMapSessionKind,
        frame: WorldFrameState,
        kept: WorldMappingStatus?,
        now: WorldMappingStatus
    ) -> WorldMapSaveDecision {
        func decision(saves: Bool, otherwise reason: WorldMapSkipReason) -> WorldMapSaveDecision {
            WorldMapSaveDecision(saves: saves, isGoodForComingBack: now.isGoodForComingBack, skipReason: saves ? nil : reason)
        }
        if session == .comeBack {
            return decision(saves: false, otherwise: .comeBackKeepsTheScanMap)
        }
        if moment == .endOfScan {
            return decision(saves: true, otherwise: .sessionNotReady)
        }
        guard frame == .held else {
            return decision(saves: false, otherwise: .positionNotHeld)
        }
        let kept = kept ?? .notAvailable
        let isBetterOrAsGood: Bool
        switch moment {
        case .endOfScan, .statusImproved:
            isBetterOrAsGood = now > kept
        case .cameraScreenClosed:
            isBetterOrAsGood = now >= kept && now != .notAvailable
        }
        return decision(saves: isBetterOrAsGood, otherwise: .notBetterThanKeptMap)
    }

    /// The one line of the flight recorder when a map is not saved. With the line "come back:
    /// map of the scan" it lets the lab logs show whether keeping the map of the scan helps.
    public static func skipLine(
        reason: WorldMapSkipReason, moment: WorldMapSaveMoment, session: WorldMapSessionKind,
        frame: WorldFrameState, hasGivenUp: Bool, now: WorldMappingStatus, kept: WorldMapRecord?
    ) -> String {
        "world map not saved: reason=\(reason.rawValue) moment=\(moment.rawValue) session=\(session.rawValue) "
            + "frame=\(frame.rawValue) gaveUp=\(hasGivenUp) status=\(now.rawValue) "
            + "keptStatus=\(kept?.mappingStatus.rawValue ?? "unknown") keptSavedOn=\(kept?.savedOn.rawValue ?? "unknown") "
            + "keptSession=\(kept?.session?.rawValue ?? "unknown")"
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
    /// The kind of session that took the map. Nil in files of earlier builds, whose map may
    /// come from a come back.
    public var session: WorldMapSessionKind?

    public init(
        schemaVersion: Int = SchemaVersion.current,
        roomID: UUID,
        savedAt: Date,
        mappingStatus: WorldMappingStatus,
        bytes: Int,
        anchorCount: Int,
        includesTheMarker: Bool,
        secondsToGetTheMap: Double,
        savedOn: WorldMapSaveMoment = .endOfScan,
        session: WorldMapSessionKind? = nil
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
        self.session = session
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, roomID, savedAt, mappingStatus, bytes, anchorCount, includesTheMarker, secondsToGetTheMap, savedOn, session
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
        session = try container.decodeIfPresent(WorldMapSessionKind.self, forKey: .session)
    }

    public var isGoodForComingBack: Bool {
        mappingStatus.isGoodForComingBack
    }

    /// The one line of the flight recorder.
    public var recordLine: String {
        "world map saved: status=\(mappingStatus.rawValue) bytes=\(bytes) anchors=\(anchorCount) "
            + "marker=\(includesTheMarker) secondsToGetTheMap=\(String(format: "%.2f", secondsToGetTheMap)) savedOn=\(savedOn.rawValue) session=\(session?.rawValue ?? "unknown")"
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

    /// The map first, then its record: a record never describes a map that is not there. When the record can't be
    /// written, the record of the map before goes, so it never describes the new map; a map without its record still
    /// counts, as not known.
    public static func save(mapData: Data, record: WorldMapRecord, store: any ProjectStoring, projectID: UUID) async throws {
        try await store.saveArtifact(mapData, kind: .worldMap, projectID: projectID, roomID: record.roomID)
        do {
            try await store.saveArtifact(try JSONCoding.encoder().encode(record), kind: .worldMapRecord, projectID: projectID, roomID: record.roomID)
        } catch {
            try? await store.deleteArtifact(.worldMapRecord, projectID: projectID, roomID: record.roomID)
            throw error
        }
    }
}
