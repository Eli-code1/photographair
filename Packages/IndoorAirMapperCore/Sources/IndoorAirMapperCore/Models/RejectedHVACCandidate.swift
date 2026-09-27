import Foundation

/// A detector candidate the user said is not an HVAC feature. Kept so the same spot is not suggested again.
public struct RejectedHVACCandidate: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var center: CodableVector3
    public var widthMeters: Double
    public var heightMeters: Double
    public var rejectedAt: Date

    public init(
        id: UUID = UUID(),
        center: CodableVector3,
        widthMeters: Double,
        heightMeters: Double,
        rejectedAt: Date
    ) {
        self.id = id
        self.center = center
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.rejectedAt = rejectedAt
    }
}
