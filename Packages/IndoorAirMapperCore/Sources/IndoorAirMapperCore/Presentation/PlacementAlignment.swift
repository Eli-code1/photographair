import Foundation
import simd

// Task 118, the two audits of placing (audit-placement-alignment.md and audit-placement-flow.md).

/// The alignment audit's M4: RoomPlan's room model and the scan's own ARKit frame, where every raycast placement and
/// every depth sample of the scan lives, were never compared sideways. At the end of a scan the scan's own samples are
/// measured against the model it just saved. When that measurement is strong and the two disagree, the come back's
/// target is the model moved into the scan's frame (`RoomGeometry.inTheFrameOfTheScan`), as `floorOfTheScan` already
/// does for the height: a correction then lines the live room up with the frame the stored positions were taken in, and
/// never moves raycast-placed things (the CO2 spot, tapped vents, samplers) by the model's own offset.
public struct ScanFrameOffset: Codable, Equatable, Sendable {
    /// The turn about the vertical axis and the shift on the floor plan from the scan's frame to the model's
    /// (`FrameCorrection.transform` of the estimate, its height left out).
    public var turnDegrees: Double
    public var shiftXMeters: Double
    public var shiftZMeters: Double
    public var turnErrorDegrees: Double?
    public var residualMeters: Double
    public var wallSamples: Int

    public init(turnDegrees: Double, shiftXMeters: Double, shiftZMeters: Double, turnErrorDegrees: Double?, residualMeters: Double, wallSamples: Int) {
        self.turnDegrees = turnDegrees
        self.shiftXMeters = shiftXMeters
        self.shiftZMeters = shiftZMeters
        self.turnErrorDegrees = turnErrorDegrees
        self.residualMeters = residualMeters
        self.wallSamples = wallSamples
    }

    /// From the numbers of the scan's frame to the numbers of the room model.
    public var modelFromScan: simd_float4x4 {
        var matrix = simd_float4x4(simd_quatf(angle: Float(turnDegrees) * .pi / 180, axis: SIMD3(0, 1, 0)))
        matrix.columns.3 = SIMD4(Float(shiftXMeters), 0, Float(shiftZMeters), 1)
        return matrix
    }

    /// The scan's own samples (the capture's, in its frame) against the model the scan saved. The offset is nil unless
    /// the estimate is a correction with strong evidence (`ComeBackCorrection.evidence`) within the come back's own
    /// limits (30 cm, 5 degrees; review m3: beyond them it is not believed, so not measured); the outcome is always
    /// stored (review M2), and the line says what was found, for the iPad walks that tell whether the two disagree.
    public static func measure(samples: [ScanAlignmentSample], geometry: RoomGeometry, scan: ScanAlignmentResult?)
        -> (offset: ScanFrameOffset?, outcome: ScanFrameMeasured, line: String) {
        let prefix = "scan frame against the room model: "
        let estimate = FrameCorrectionEstimator.estimate(samples: samples, geometry: geometry, scan: scan)
        switch estimate {
        case .notNeeded:
            return (nil, .withinTwoCentimeters, prefix + "notNeeded (within 2 cm and 0.3 degrees) samples=\(samples.count)")
        case .cannotTell(let reason):
            return (nil, .notMeasured, prefix + "unmeasured (\(reason.rawValue)) samples=\(samples.count)")
        case .correction(let correction):
            guard ComeBackCorrection.isWithinTheLimits(correction) else {
                return (nil, .notMeasured, prefix + correction.fullLine + " outside the limits of a correction, so not measured samples=\(samples.count)")
            }
            let evidence = ComeBackCorrection.evidence(of: correction, settleSamples: samples, geometry: geometry, scan: scan)
            let line = prefix + correction.fullLine + " " + evidence.text + " samples=\(samples.count)"
            guard evidence.isStrong else { return (nil, .weak, line + ", not used") }
            let offset = ScanFrameOffset(
                turnDegrees: Double(correction.yawDegrees), shiftXMeters: Double(correction.transform.columns.3.x),
                shiftZMeters: Double(correction.transform.columns.3.z), turnErrorDegrees: correction.turnErrorDegrees.map(Double.init),
                residualMeters: Double(correction.residualMeters), wallSamples: correction.matchedWallSamples
            )
            return (offset, .strong, line + ", the come back lines up with the scan's frame")
        }
    }
}

/// Task 118 review M2: how the end of the scan's measurement of its own frame came out, always kept in
/// `scan-alignment.json`, so "the model is the scan's frame" and "nobody knows" are told apart.
public enum ScanFrameMeasured: String, Codable, Sendable, CaseIterable {
    /// Measured with strong evidence, off by `scanFrameOffset`.
    case strong
    /// Measured: the model lies on the scan's frame within 2 cm and 0.3 degrees.
    case withinTwoCentimeters
    /// A measurement whose evidence was weak: not used.
    case weak
    /// Not measured (too little seen, no depth, beyond the limits of a correction).
    case notMeasured
}

public extension ScanAlignmentDocument {
    /// True when the scan's frame was measured (strong or within 2 cm): then a strong correction is kept on its own
    /// evidence and every check of a visit corrects. False for rooms scanned before task 118 and weak or missing
    /// measurements: build 100's rule (review M2).
    var scanFrameIsKnown: Bool {
        scanFrameMeasured == .strong || scanFrameMeasured == .withinTwoCentimeters
    }
}

public extension RoomGeometry {
    /// The room model moved into the frame of the scan (`ScanFrameOffset`): the target of every position check and
    /// correction of the room. Unchanged without an offset.
    func inTheFrameOfTheScan(_ offset: ScanFrameOffset?) -> RoomGeometry {
        guard let offset else { return self }
        let scanFromModel = offset.modelFromScan.inverse
        var moved = self
        moved.surfaces = surfaces.map { surface in
            var copy = surface
            if let transform = try? SpatialTransform(validating: scanFromModel * surface.transform.simdMatrix) { copy.transform = transform }
            return copy
        }
        moved.objects = objects.map { object in
            var copy = object
            if let transform = try? SpatialTransform(validating: scanFromModel * object.transform.simdMatrix) { copy.transform = transform }
            return copy
        }
        return moved
    }
}

/// The alignment audit's M1 and m4: what every position check measured, for the recorder.
public enum FrameEstimateLines {
    /// Per facing of walls, the signed median distance of the wall samples within the check's tolerance of their walls,
    /// positive in front of the wall: for a shift along one axis, the two walls that face each other read +d and -d,
    /// which is the offset itself.
    public static func signedMedians(samples: [ScanAlignmentSample], geometry: RoomGeometry) -> String {
        let planes = RoomModelPlanes.planes(of: geometry).filter { !$0.isFurniture && !$0.isOpening }
        let sameFacing = Double(ScanAlignmentConstants.parallelNormalLimitDegrees) / 2
        var groups: [(degrees: Double, distances: [Float])] = []
        for sample in samples where sample.source == .depth && sample.isOnVerticalSurface == true {
            guard let normal = sample.normal, let found = RoomModelPlanes.match(
                position: sample.position, normal: normal, planes: planes,
                searchDistance: Float(ScanAlignmentConstants.toleranceMeters),
                normalLimitDegrees: ScanAlignmentConstants.parallelNormalLimitDegrees
            ) else { continue }
            let degrees = RoomModelPlanes.facingDegrees(of: found.facing)
            if let index = groups.firstIndex(where: { RoomModelPlanes.degreesBetween($0.degrees, degrees) <= sameFacing }) {
                groups[index].distances.append(found.distance)
            } else {
                groups.append((degrees, [found.distance]))
            }
        }
        guard !groups.isEmpty else { return "signedMedians=none" }
        let locale = Locale(identifier: "en_US_POSIX")
        return groups.sorted { $0.degrees < $1.degrees }.map { group in
            let sorted = group.distances.sorted()
            let median = sorted[sorted.count / 2]
            return "facing=\(Int(group.degrees.rounded()) % 360) signedMedian=" + String(format: "%+.3f", locale: locale, median)
                + " m samples=\(sorted.count)"
        }.joined(separator: "; ")
    }

    /// One line per check: the full estimate, or why it couldn't measure ("unmeasured"), and the signed medians.
    public static func checkLine(_ estimate: FrameCorrectionEstimate, samples: [ScanAlignmentSample], geometry: RoomGeometry) -> String {
        let what: String
        switch estimate {
        case .correction(let correction):
            what = correction.fullLine
        case .notNeeded:
            what = "within 2 cm and 0.3 degrees (notNeeded)"
        case .cannotTell(let reason):
            what = "unmeasured (\(reason.rawValue))"
        }
        return "position check estimate: " + what + "; " + signedMedians(samples: samples, geometry: geometry)
    }
}

/// The flow audit's M2: how the frame was lined up when a position was taken with the camera, kept with the position
/// (`AnnotationProvenance.frameAlignment`) and in the export, so a reader can tell a position on a measured frame from
/// one on a frame that was only checked loosely.
public struct FrameAlignmentRecord: Codable, Hashable, Sendable {
    public enum Correction: String, Codable, Sendable, CaseIterable {
        /// A correction was applied and kept: the frame was measured and lined up with the scan.
        case appliedAndKept
        /// A correction was applied and taken back: the samples after it disagreed.
        case appliedAndTakenBack
        /// No correction: none needed, the measurement was weak or unmeasured (`reason`).
        case none
    }

    public enum Evidence: String, Codable, Sendable, CaseIterable {
        case strong, weak
    }

    public var correction: Correction
    /// What the check measured: the shift at the middle of its samples and the turn (applied or not).
    public var shiftMeters: Double?
    public var turnDegrees: Double?
    public var residualMeters: Double?
    public var evidence: Evidence?
    /// Why, in the recorder's words (`weakEvidence`, `notNeeded`, `cannotTell`, `samplesDisagreed`, ...).
    public var reason: String?

    public init(correction: Correction, shiftMeters: Double? = nil, turnDegrees: Double? = nil, residualMeters: Double? = nil,
                evidence: Evidence? = nil, reason: String? = nil) {
        self.correction = correction
        self.shiftMeters = shiftMeters
        self.turnDegrees = turnDegrees
        self.residualMeters = residualMeters
        self.evidence = evidence
        self.reason = reason
    }

    private static func rounded(_ value: Float) -> Double {
        (Double(value) * 1000).rounded() / 1000
    }

    public static func correction(_ correction: FrameCorrection, kept: Bool, evidence: ComeBackCorrection.Evidence?, reason: String? = nil) -> FrameAlignmentRecord {
        FrameAlignmentRecord(
            correction: kept ? .appliedAndKept : .appliedAndTakenBack, shiftMeters: rounded(correction.movedMeters),
            turnDegrees: rounded(correction.yawDegrees), residualMeters: rounded(correction.residualMeters),
            evidence: evidence.map { $0.isStrong ? .strong : .weak }, reason: reason
        )
    }

    /// Review m2 of task 118: the record for what is placed after a check, given the visit's record before it. A kept
    /// correction from an earlier check stays the record while it is in force (a later check that finds the frame within
    /// 2 cm doesn't make the frame uncorrected), with what the later check found in its reason.
    public static func forTheVisit(_ new: FrameAlignmentRecord, previous: FrameAlignmentRecord?, correctionInForce: Bool) -> FrameAlignmentRecord {
        guard new.correction == .none, correctionInForce, var kept = previous, kept.correction == .appliedAndKept else { return new }
        let earlier = (kept.reason ?? "kept").components(separatedBy: "; a later check: ").first ?? "kept"
        kept.reason = earlier + "; a later check: " + (new.reason ?? "none")
        return kept
    }

    /// No correction; `measured` is what the estimate found when it found one (weak, or outside the limits).
    public static func none(reason: String, measured: FrameCorrection? = nil, evidence: ComeBackCorrection.Evidence? = nil) -> FrameAlignmentRecord {
        FrameAlignmentRecord(
            correction: .none, shiftMeters: measured.map { rounded($0.movedMeters) }, turnDegrees: measured.map { rounded($0.yawDegrees) },
            residualMeters: measured.map { rounded($0.residualMeters) }, evidence: evidence.map { $0.isStrong ? .strong : .weak }, reason: reason
        )
    }
}

/// The alignment audit's S6: the floor read from one look wanders by about 2 cm from look to look, so the visit's
/// height shift is the median of what its passed checks found, acting from 1.5 cm (`TrueFloorShift`).
public struct FloorReadings: Equatable, Sendable {
    public private(set) var values: [Double] = []

    public init() {}

    public mutating func add(_ change: Double) {
        guard change.isFinite else { return }
        values.append(change)
    }

    public var median: Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// The shift for what is drawn: the median, when it lies between `smallestOfTheMedianMeters` and `largestMeters`.
    public var shift: Double {
        guard let median else { return 0 }
        let size = abs(median)
        guard size >= TrueFloorShift.smallestOfTheMedianMeters, size <= TrueFloorShift.largestMeters else { return 0 }
        return median
    }
}

public extension TrueFloorShift {
    /// Task 118 (S6): the median of a visit's floor readings acts from this. One look reads the floor to about 2 cm
    /// (build 99: 3.2 and 1.3 cm 12 s apart); the median of several is better, and 1.5 cm is still above its noise.
    static let smallestOfTheMedianMeters: Double = 0.015
}

/// The alignment audit's S7: ARKit's first normal frame with the map's marker is not yet where it ends up. In build 99 it
/// jumped twice within 52 ms as it lined up with its map, and "found" came on the second. The room counts as found once
/// the match has held for `heldSeconds` without a camera jump.
public struct RoomMatchSettling: Equatable, Sendable {
    /// Ten times the 52 ms between ARKit's two jumps of build 99, and short against the 2 s the pose settles after it.
    public static let heldSeconds: TimeInterval = 0.5
    private var matchedSince: TimeInterval?

    public init() {}

    /// One look: true once the room has been matched for `heldSeconds` with no camera jump.
    public mutating func observe(isMatched: Bool, cameraJumped: Bool, at time: TimeInterval) -> Bool {
        guard isMatched else {
            matchedSince = nil
            return false
        }
        guard let since = matchedSince, !cameraJumped else {
            matchedSince = time
            return false
        }
        return time - since >= Self.heldSeconds - 1e-9
    }
}
