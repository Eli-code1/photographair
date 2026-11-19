import Foundation

/// Task b109 (the owner, 2026-11-18: "I think location should be automatically recorded"): where the iPad was when a
/// scan of the room started, so the lab can link the room to its building. Saved in room.json under `location`; a room
/// without one has no key (older rooms, a person who said no, the demo project).
public struct RoomLocation: Codable, Equatable, Sendable {
    /// Degrees, WGS 84, as iPadOS gives them.
    public var latitude: Double
    public var longitude: Double
    /// How far off the fix may be, in metres (iPadOS's horizontal accuracy).
    public var horizontalAccuracyMeters: Double
    /// True when the person let the app have only an approximate location.
    public var isApproximate: Bool
    /// When iPadOS took the fix.
    public var takenAt: Date

    public init(latitude: Double, longitude: Double, horizontalAccuracyMeters: Double, isApproximate: Bool, takenAt: Date) {
        self.latitude = latitude
        self.longitude = longitude
        self.horizontalAccuracyMeters = horizontalAccuracyMeters
        self.isApproximate = isApproximate
        self.takenAt = takenAt
    }
}

/// One fix when a scan starts, never a stream: the app listens until a fix is good enough or the wait is over,
/// whichever comes first, and keeps the most exact fix it heard. The scan never waits for it.
public enum RoomLocationRule {
    /// A fix closer than this ends the wait.
    public static let goodEnoughMeters = 100.0
    /// The longest the app listens after a scan starts.
    public static let longestWaitSeconds: TimeInterval = 15
    /// A fix iPadOS kept from before can still be of this building when it is only a moment old.
    public static let oldestFixBeforeTheStart: TimeInterval = 10

    /// An approximate fix gets no better, so the first one ends the wait.
    public static func isGoodEnough(_ fix: RoomLocation) -> Bool {
        fix.isApproximate || fix.horizontalAccuracyMeters < goodEnoughMeters
    }

    public static func stops(best: RoomLocation?, startedAt: Date, now: Date) -> Bool {
        if let best, isGoodEnough(best) { return true }
        return now.timeIntervalSince(startedAt) >= longestWaitSeconds
    }

    /// The more exact of the two; with the same accuracy, the newer one.
    public static func better(_ kept: RoomLocation?, _ new: RoomLocation) -> RoomLocation {
        guard let kept else { return new }
        return new.horizontalAccuracyMeters <= kept.horizontalAccuracyMeters ? new : kept
    }

    /// iPadOS marks a fix it can't stand behind with a negative accuracy; an old fix may be of another place.
    public static func isUsable(_ fix: RoomLocation, startedAt: Date) -> Bool {
        fix.horizontalAccuracyMeters.isFinite && fix.horizontalAccuracyMeters >= 0
            && fix.latitude.isFinite && fix.longitude.isFinite
            && (-90...90).contains(fix.latitude) && (-180...180).contains(fix.longitude)
            && fix.takenAt.timeIntervalSince(startedAt) >= -oldestFixBeforeTheStart
    }
}

/// Puts a fix into the room's record. The newest fix replaces the one before (Scan Again, or a person who changed to an
/// approximate location since). The room's `updatedAt` stays: the person didn't change the room.
public enum RoomLocationSaving {
    /// Fix round 1 (review finding 1): one step of the store (`ProjectStoring.updateRoom`) that sets `location` and
    /// nothing else on the newest record, so it can't undo the scan's reset or completion. False when the room is gone
    /// (a "Scan as New Room" room removed again; it is never made again) or room.json couldn't be written.
    public static func save(_ location: RoomLocation, store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> Bool {
        do {
            _ = try await store.updateRoom(projectID: projectID, roomID: roomID) { $0.location = location }
            return true
        } catch {
            return false
        }
    }
}
