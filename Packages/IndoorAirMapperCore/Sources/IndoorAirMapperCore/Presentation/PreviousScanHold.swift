import Foundation

/// Task b119: the scan of a room that a new capture replaces, held in memory until the new scan is
/// saved. The copy lives as long as the app does (review finding 3): holding the files on disk, so a
/// copy survives the app being closed during the capture, is a follow-up.
///
/// Found in Eli's basement on build 91 (2026-11-22): a 113 second scan was saved, Scan Again
/// removed it two seconds into the next capture, that capture failed five seconds later, and the
/// room was left with no scan. Now the files go as before (nothing of a new scan is saved next to
/// files of the previous one), but a copy of them is held, and a capture that saves nothing puts
/// the scan before it back.
public struct HeldScan: Equatable, Sendable {
    public var scanStatus: ScanStatus
    public var geometrySource: GeometrySource?
    public var scanCompletedAt: Date?
    public var geometry: RoomGeometry?
    public var artifacts: [RoomArtifact: Data]
    public var thumbnails: [UUID: Data]

    /// For the recorder: what the copy holds in memory.
    public var byteCount: Int {
        artifacts.values.reduce(0) { $0 + $1.count } + thumbnails.values.reduce(0) { $0 + $1.count }
    }
}

public enum PreviousScanHold {
    /// Every file a scan writes in its own coordinate frame, the scan marks with them.
    public static let artifacts: [RoomArtifact] = [
        .capturedRoom, .capturedRoomData, .usdz, .scanAlignment, .hvacCandidates, .worldMap, .worldMapRecord, .scanMarks
    ]

    /// A copy of the room's scan, nil when the room has none.
    public static func hold(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> HeldScan? {
        guard let room = try? await store.loadRoom(projectID: projectID, roomID: roomID) else { return nil }
        let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
        guard room.scanStatus != .notScanned || geometry != nil else { return nil }
        var files: [RoomArtifact: Data] = [:]
        for kind in artifacts {
            if let data = await store.loadArtifact(kind, projectID: projectID, roomID: roomID) {
                files[kind] = data
            }
        }
        var thumbnails: [UUID: Data] = [:]
        for id in candidateIDs(in: files[.hvacCandidates]) {
            if let data = await store.loadCandidateThumbnail(candidateID: id, projectID: projectID, roomID: roomID) {
                thumbnails[id] = data
            }
        }
        return HeldScan(
            scanStatus: room.scanStatus, geometrySource: room.geometrySource, scanCompletedAt: room.scanCompletedAt,
            geometry: geometry, artifacts: files, thumbnails: thumbnails
        )
    }

    /// Puts the held scan back. Whatever the capture that saved nothing wrote goes first; what the
    /// user entered on the room in the meantime (its name, its notes) stays.
    public static func restore(_ held: HeldScan, store: any ProjectStoring, projectID: UUID, roomID: UUID, at date: Date) async throws {
        for kind in artifacts {
            if let data = held.artifacts[kind] {
                try await store.saveArtifact(data, kind: kind, projectID: projectID, roomID: roomID)
            } else {
                try await store.deleteArtifact(kind, projectID: projectID, roomID: roomID)
            }
        }
        try await store.deleteCandidateThumbnails(projectID: projectID, roomID: roomID, keeping: Set(held.thumbnails.keys))
        for (id, data) in held.thumbnails {
            try await store.saveCandidateThumbnail(data, candidateID: id, projectID: projectID, roomID: roomID)
        }
        if let geometry = held.geometry {
            try await store.saveGeometry(geometry, projectID: projectID, roomID: roomID)
        } else {
            try await store.deleteGeometry(projectID: projectID, roomID: roomID)
        }
        // The record last: until here the room says "not scanned", as it did during the capture.
        _ = try await store.updateRoom(projectID: projectID, roomID: roomID) { room in
            room.scanStatus = held.scanStatus
            room.geometrySource = held.geometrySource
            room.scanCompletedAt = held.scanCompletedAt
            room.updatedAt = date
        }
    }

    private static func candidateIDs(in data: Data?) -> Set<UUID> {
        guard let data, let document = try? HVACCandidatesDocument.decode(from: data) else { return [] }
        let all = document.candidates + document.unshownCandidates + document.dismissedDuringScan
        return Set(all.map(\.id)).union(document.thumbnails.map(\.candidateID))
    }
}
