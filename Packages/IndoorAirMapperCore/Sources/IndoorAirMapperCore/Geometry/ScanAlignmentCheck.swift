import Foundation
import simd

/// Limits of the scan alignment check (spec §145).
public enum ScanAlignmentConstants {
    /// A sample agrees with the room model when it is at most this far from a scanned wall.
    /// LiDAR raycasts on a wall a few meters away are good to a few centimeters.
    public static let toleranceMeters: Double = 0.10
    /// Fewer usable samples than this say nothing either way.
    public static let minimumSampleCount = 8
    /// Samples on furniture with upright faces never agree, and neither do samples on walls
    /// that RoomPlan left out of its model. So a scan that lines up is far from 100 percent.
    /// Measured on the test device with samples on vertical surfaces only, 16 scans: in the 11
    /// scans that lined up, 24 to 40 percent of the samples agreed (16 to 27 samples). In the
    /// 5 scans whose model was turned by 76 to 81 degrees, none of 55 to 57 samples agreed.
    /// A limit of 30 percent called 5 of the 11 good scans suspect. 10 percent is less than half
    /// of the lowest good value and still far above what a turned scan reached.
    public static let minimumAgreeingFraction: Double = 0.1
    /// A share alone is not enough when there are few samples: one or two can agree by chance.
    /// The good scans had at least 16 agreeing samples.
    public static let minimumAgreeingCount = 5
    /// A sample counts as lying on a vertical surface when the normal of the surface is at most
    /// this far from horizontal.
    public static let verticalNormalLimitDegrees: Float = 30
    /// Samples are taken all through a capture, so walls seen during the walk are represented.
    public static let secondsBetweenSamplesDuringCapture: TimeInterval = 2
    public static let maximumSamplesDuringCapture = 200
}

public enum ScanAlignmentVerdict: String, Codable, Sendable {
    /// Positions found by the camera line up with the room model.
    case aligned
    /// Too few positions line up. Annotations placed now could be in the wrong place.
    case suspect
    /// Not enough samples on walls, or no walls in the model. Nothing can be said.
    case insufficientData
}

/// One position found by raycasting, with the normal of the surface that was hit.
public struct ScanAlignmentSample: Equatable, Sendable {
    public var position: SIMD3<Float>
    public var normal: SIMD3<Float>?

    public init(position: SIMD3<Float>, normal: SIMD3<Float>?) {
        self.position = position
        self.normal = normal
    }

    /// Nil when the sample has no usable normal or position.
    public var isOnVerticalSurface: Bool? {
        guard let normal, position.x.isFinite, position.y.isFinite, position.z.isFinite else { return nil }
        let length = simd_length(normal)
        guard length.isFinite, length > 0 else { return nil }
        // World Y is up, so the Y part of the unit normal is the sine of its angle to the horizontal.
        let limit = sin(ScanAlignmentConstants.verticalNormalLimitDegrees * .pi / 180)
        return abs(normal.y / length) <= limit
    }
}

public struct ScanAlignmentResult: Codable, Equatable, Sendable {
    /// Samples on vertical surfaces that were compared.
    public var sampleCount: Int
    /// Compared samples within the tolerance of a vertical surface of the model.
    public var agreeingCount: Int
    /// Samples that were left out: on floors, ceilings, or sloped surfaces, or without a usable normal.
    public var ignoredSampleCount: Int
    /// Nil when nothing could be compared.
    public var medianDistanceMeters: Double?
    public var verdict: ScanAlignmentVerdict

    public init(sampleCount: Int, agreeingCount: Int, ignoredSampleCount: Int, medianDistanceMeters: Double?, verdict: ScanAlignmentVerdict) {
        self.sampleCount = sampleCount
        self.agreeingCount = agreeingCount
        self.ignoredSampleCount = ignoredSampleCount
        self.medianDistanceMeters = medianDistanceMeters
        self.verdict = verdict
    }

    private enum CodingKeys: String, CodingKey {
        case sampleCount, agreeingCount, ignoredSampleCount, medianDistanceMeters, verdict
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sampleCount = try container.decode(Int.self, forKey: .sampleCount)
        agreeingCount = try container.decode(Int.self, forKey: .agreeingCount)
        // Files written by the first version of the check do not have this field.
        ignoredSampleCount = try container.decodeIfPresent(Int.self, forKey: .ignoredSampleCount) ?? 0
        medianDistanceMeters = try container.decodeIfPresent(Double.self, forKey: .medianDistanceMeters)
        verdict = try container.decode(ScanAlignmentVerdict.self, forKey: .verdict)
    }
}

/// Why a scan has no result of the alignment check.
public enum ScanAlignmentNotCheckedReason: String, Codable, Sendable {
    /// The coordinate frame of the scan was not in place after the scan, so no position could be determined.
    case frameNotHeld
    /// The capture was simulated (no LiDAR), so there is nothing to compare.
    case simulatedCapture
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
    /// True when the check could not say anything and the user chose "Continue".
    public var acknowledgedUnchecked: Bool
    /// Set when the check did not run at all. The check is then due as soon as it can run.
    public var notChecked: ScanAlignmentNotCheckedReason?

    public init(
        schemaVersion: Int = SchemaVersion.current,
        roomID: UUID,
        checkedAt: Date,
        result: ScanAlignmentResult,
        userOverride: Bool = false,
        acknowledgedUnchecked: Bool = false,
        notChecked: ScanAlignmentNotCheckedReason? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.checkedAt = checkedAt
        self.result = result
        self.userOverride = userOverride
        self.acknowledgedUnchecked = acknowledgedUnchecked
        self.notChecked = notChecked
    }

    /// The document of a scan whose check could not run.
    public static func notChecked(roomID: UUID, at date: Date, reason: ScanAlignmentNotCheckedReason) -> ScanAlignmentDocument {
        let result = ScanAlignmentResult(sampleCount: 0, agreeingCount: 0, ignoredSampleCount: 0, medianDistanceMeters: nil, verdict: .insufficientData)
        return ScanAlignmentDocument(roomID: roomID, checkedAt: date, result: result, notChecked: reason)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, roomID, checkedAt, result, userOverride, acknowledgedUnchecked, notChecked
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        roomID = try container.decode(UUID.self, forKey: .roomID)
        checkedAt = try container.decode(Date.self, forKey: .checkedAt)
        result = try container.decode(ScanAlignmentResult.self, forKey: .result)
        userOverride = try container.decodeIfPresent(Bool.self, forKey: .userOverride) ?? false
        acknowledgedUnchecked = try container.decodeIfPresent(Bool.self, forKey: .acknowledgedUnchecked) ?? false
        notChecked = try container.decodeIfPresent(ScanAlignmentNotCheckedReason.self, forKey: .notChecked)
    }

    /// Placing needs a scan that lines up, or the recorded choice of the user that fits the verdict.
    public var allowsPlacement: Bool {
        switch result.verdict {
        case .aligned:
            return true
        case .suspect:
            return userOverride
        case .insufficientData:
            return acknowledgedUnchecked
        }
    }

    /// True when the check never ran for a reason that can go away, so it should run when it can.
    public var needsCheck: Bool {
        notChecked == .frameNotHeld
    }
}

/// Keeps the samples taken during one capture. Only positions and normals are kept, never frames.
public struct ScanAlignmentSampleCollector: Sendable {
    public private(set) var samples: [ScanAlignmentSample] = []
    private var lastAdded: TimeInterval?

    public init() {}

    /// True when it is time to take the next samples and there is still room for them.
    public func isDue(at time: TimeInterval) -> Bool {
        guard samples.count < ScanAlignmentConstants.maximumSamplesDuringCapture else { return false }
        guard let lastAdded else { return true }
        return time - lastAdded >= ScanAlignmentConstants.secondsBetweenSamplesDuringCapture
    }

    public mutating func add(_ newSamples: [ScanAlignmentSample], at time: TimeInterval) {
        lastAdded = time
        let room = ScanAlignmentConstants.maximumSamplesDuringCapture - samples.count
        samples.append(contentsOf: newSamples.prefix(max(room, 0)))
    }
}

/// Checks that positions determined by raycasting are in the same coordinate frame as the room
/// model of the scan.
///
/// Why: on the device, RoomPlan sometimes reported a room that was turned by 73 to 79 degrees
/// about the vertical axis against the ARKit world frame (seen in short scans). Annotations are
/// placed by raycast in the ARKit frame, so in such a scan they would not match the room model.
///
/// Only samples on vertical surfaces are compared, and only with the vertical surfaces of the
/// model. A turn about the vertical axis hardly moves points of the floor or the ceiling near the
/// origin, so those would agree with a turned model and hide the error.
public enum ScanAlignmentCheck {
    static let verticalKinds: Set<SurfaceKind> = [.wall, .door, .window, .opening]

    public static func evaluate(samples: [ScanAlignmentSample], geometry: RoomGeometry) -> ScanAlignmentResult {
        let vertical = samples.filter { $0.isOnVerticalSurface == true }
        let rectangles = geometry.surfaces.filter { verticalKinds.contains($0.kind) }.map(\.worldCorners)
        let distances = vertical
            .compactMap { sample in
                rectangles.compactMap { DerivedMetrics.distanceToRectangle(point: sample.position, corners: $0) }.min()
            }
            .filter(\.isFinite)
            .sorted()

        let agreeing = distances.filter { $0 <= ScanAlignmentConstants.toleranceMeters }.count
        return ScanAlignmentResult(
            sampleCount: vertical.count,
            agreeingCount: agreeing,
            ignoredSampleCount: samples.count - vertical.count,
            medianDistanceMeters: distances.isEmpty ? nil : distances[distances.count / 2],
            verdict: verdict(comparedCount: distances.count, agreeingCount: agreeing)
        )
    }

    private static func verdict(comparedCount: Int, agreeingCount: Int) -> ScanAlignmentVerdict {
        guard comparedCount >= ScanAlignmentConstants.minimumSampleCount else { return .insufficientData }
        guard agreeingCount >= ScanAlignmentConstants.minimumAgreeingCount else { return .suspect }
        let fraction = Double(agreeingCount) / Double(comparedCount)
        return fraction >= ScanAlignmentConstants.minimumAgreeingFraction ? .aligned : .suspect
    }
}
