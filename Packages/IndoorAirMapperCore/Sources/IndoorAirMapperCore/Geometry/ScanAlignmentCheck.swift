import Foundation
import simd

/// Limits of the scan alignment check (spec §145).
public enum ScanAlignmentConstants {
    /// A raycast hit agrees with the room model when it is at most this far from a scanned surface.
    /// LiDAR raycasts on a wall a few meters away are good to a few centimeters.
    public static let toleranceMeters: Double = 0.10
    /// Fewer usable hits than this say nothing either way.
    public static let minimumSampleCount = 8
    /// Hits on furniture and clutter never agree, because only walls, floors, doors, windows, and
    /// openings are compared. So an aligned scan is far from 100 percent. A scan whose model is
    /// turned against the camera view has close to no agreeing hits.
    public static let minimumAgreeingFraction: Double = 0.5
}

public enum ScanAlignmentVerdict: String, Codable, Sendable {
    /// Positions found by the camera line up with the room model.
    case aligned
    /// Too few positions line up. Annotations placed now could be in the wrong place.
    case suspect
    /// Not enough hits or no surfaces to compare with. Nothing can be said.
    case insufficientData
}

public struct ScanAlignmentResult: Codable, Equatable, Sendable {
    /// Finite hits that were compared.
    public var sampleCount: Int
    /// Hits within the tolerance of a surface.
    public var agreeingCount: Int
    /// Nil when nothing could be compared.
    public var medianDistanceMeters: Double?
    public var verdict: ScanAlignmentVerdict

    public init(sampleCount: Int, agreeingCount: Int, medianDistanceMeters: Double?, verdict: ScanAlignmentVerdict) {
        self.sampleCount = sampleCount
        self.agreeingCount = agreeingCount
        self.medianDistanceMeters = medianDistanceMeters
        self.verdict = verdict
    }
}

/// Root of scan-alignment.json
public struct ScanAlignmentDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var roomID: UUID
    public var checkedAt: Date
    public var result: ScanAlignmentResult
    /// True when the verdict was `suspect` and the user chose "Continue Anyway". Annotations of
    /// such a room may not line up with the room model, and readers of an export must be able to see that.
    public var userOverride: Bool

    public init(
        schemaVersion: Int = SchemaVersion.current,
        roomID: UUID,
        checkedAt: Date,
        result: ScanAlignmentResult,
        userOverride: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.checkedAt = checkedAt
        self.result = result
        self.userOverride = userOverride
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, roomID, checkedAt, result, userOverride
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        roomID = try container.decode(UUID.self, forKey: .roomID)
        checkedAt = try container.decode(Date.self, forKey: .checkedAt)
        result = try container.decode(ScanAlignmentResult.self, forKey: .result)
        userOverride = try container.decodeIfPresent(Bool.self, forKey: .userOverride) ?? false
    }

    /// Nothing may be placed in a room whose model may not line up, until the user scans again
    /// or explicitly chooses to continue.
    public var blocksPlacement: Bool {
        result.verdict == .suspect && !userOverride
    }
}

/// Checks that positions determined by raycasting are in the same coordinate frame as the room
/// model of the scan.
///
/// Why: on the device, RoomPlan sometimes reported a room that was turned by 75 to 80 degrees
/// about the vertical axis against the ARKit world frame (seen in short scans). Annotations are
/// placed by raycast in the ARKit frame, so in such a scan they would not match the room model.
/// Raycast hits taken right after the scan mostly land on walls and the floor. If they do not lie
/// on the scanned surfaces, the two frames disagree.
public enum ScanAlignmentCheck {
    /// `hits` are world positions in meters. Non-finite hits are ignored.
    public static func evaluate(hits: [SIMD3<Float>], geometry: RoomGeometry) -> ScanAlignmentResult {
        let samples = hits.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        let rectangles = geometry.surfaces.map(\.worldCorners)
        let distances = samples
            .compactMap { hit in
                rectangles.compactMap { DerivedMetrics.distanceToRectangle(point: hit, corners: $0) }.min()
            }
            .filter(\.isFinite)
            .sorted()

        let agreeing = distances.filter { $0 <= ScanAlignmentConstants.toleranceMeters }.count
        let median = distances.isEmpty ? nil : distances[distances.count / 2]
        return ScanAlignmentResult(
            sampleCount: samples.count,
            agreeingCount: agreeing,
            medianDistanceMeters: median,
            verdict: verdict(comparedCount: distances.count, agreeingCount: agreeing)
        )
    }

    private static func verdict(comparedCount: Int, agreeingCount: Int) -> ScanAlignmentVerdict {
        guard comparedCount >= ScanAlignmentConstants.minimumSampleCount else { return .insufficientData }
        let fraction = Double(agreeingCount) / Double(comparedCount)
        return fraction >= ScanAlignmentConstants.minimumAgreeingFraction ? .aligned : .suspect
    }
}
