import Foundation

/// Metadata saved next to an opt-in training image (spec §44), so a future model can learn from
/// what the user accepted or rejected.
public struct HVACTrainingSample: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var accepted: Bool
    public var assignedType: HVACType?
    /// Normalized x, y, width, height in the source image.
    public var boundingBox: [Double]
    public var widthMeters: Double?
    public var heightMeters: Double?
    public var surfaceContext: String
    public var capturedAt: Date

    public init(
        schemaVersion: Int = SchemaVersion.current,
        accepted: Bool,
        assignedType: HVACType? = nil,
        boundingBox: [Double],
        widthMeters: Double? = nil,
        heightMeters: Double? = nil,
        surfaceContext: String,
        capturedAt: Date
    ) {
        self.schemaVersion = schemaVersion
        self.accepted = accepted
        self.assignedType = assignedType
        self.boundingBox = boundingBox
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.surfaceContext = surfaceContext
        self.capturedAt = capturedAt
    }
}
