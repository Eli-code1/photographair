import Foundation

/// A detector candidate the user said is not an HVAC feature. Kept so the same spot is not suggested again.
public struct RejectedHVACCandidate: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var center: CodableVector3
    public var widthMeters: Double
    public var heightMeters: Double
    public var rejectedAt: Date
    /// Task 33. The candidate's plane normal, nil in files written before.
    public var normal: CodableVector3?
    /// Task 33. The candidate as it was when rejected, so it can be listed as "Rejected before"
    /// and brought back. Nil in files written before.
    public var candidate: HVACCandidate?
    /// Task 33. `RoomRecord.scanCompletedAt` of the scan the candidate was found in. Positions of
    /// another scan of the room are in another coordinate frame and are not compared with it.
    /// Nil in files written before, and for a room whose scan has no date.
    public var scanCompletedAt: Date?

    public init(
        id: UUID = UUID(),
        center: CodableVector3,
        widthMeters: Double,
        heightMeters: Double,
        rejectedAt: Date,
        normal: CodableVector3? = nil,
        candidate: HVACCandidate? = nil,
        scanCompletedAt: Date? = nil
    ) {
        self.id = id
        self.center = center
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.rejectedAt = rejectedAt
        self.normal = normal
        self.candidate = candidate
        self.scanCompletedAt = scanCompletedAt
    }

    /// The record kept when the user rejects `candidate` in a scan completed at `scanCompletedAt`.
    public init(rejecting candidate: HVACCandidate, scanCompletedAt: Date?, at date: Date) {
        self.init(
            center: candidate.center,
            widthMeters: Double(candidate.widthMeters),
            heightMeters: Double(candidate.heightMeters),
            rejectedAt: date,
            normal: candidate.normal,
            candidate: candidate,
            scanCompletedAt: scanCompletedAt
        )
    }

    /// Whether a position of the scan completed at `roomScanCompletedAt` can be compared with this
    /// record. After a rescan with a new coordinate frame it cannot: the same numbers mean another
    /// place in the room. A record from a dated scan is not compared while the room has no
    /// completed scan (a new capture is running). Records without a scan date (older files,
    /// fixture rooms) are compared, as they always were: it is not known which scan they came from.
    public func isComparable(withScanCompletedAt roomScanCompletedAt: Date?) -> Bool {
        guard let scanCompletedAt else { return true }
        return scanCompletedAt == roomScanCompletedAt
    }

    /// `HVACCandidate` is not Hashable. Equal records have equal ids, so the id is enough.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
