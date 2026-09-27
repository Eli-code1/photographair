import Foundation
import simd

/// One stable candidate as the review screen shows it (spec §34).
public struct HVACCandidateRow: Identifiable, Equatable, Sendable {
    public var candidate: HVACCandidate
    public var score: HVACCandidateScore
    public var contextText: String
    public var sizeText: String
    public var confidenceText: String
    public var id: UUID { candidate.id }

    public init(candidate: HVACCandidate, score: HVACCandidateScore, contextText: String, sizeText: String, confidenceText: String) {
        self.candidate = candidate
        self.score = score
        self.contextText = contextText
        self.sizeText = sizeText
        self.confidenceText = confidenceText
    }
}

public struct HVACCandidateList: Equatable, Sendable {
    /// Medium and high, best first.
    public var likely: [HVACCandidateRow]
    /// Low, shown in a collapsed "Less likely" section.
    public var lessLikely: [HVACCandidateRow]

    public init(likely: [HVACCandidateRow] = [], lessLikely: [HVACCandidateRow] = []) {
        self.likely = likely
        self.lessLikely = lessLikely
    }

    public var count: Int { likely.count + lessLikely.count }
    public var isEmpty: Bool { count == 0 }
    public var headline: String { HVACCandidateText.detectedCount(count) }

    public func row(for candidateID: UUID) -> HVACCandidateRow? {
        (likely + lessLikely).first { $0.id == candidateID }
    }
}

/// Decides which candidates the review screen lists and in which section. Scoring happens here,
/// when the screen opens, because the floor and ceiling heights of the room exist only after the scan.
public enum HVACCandidateListBuilder {
    /// `annotations`: the room's saved annotations. A candidate near a rejected spot or near ANY
    /// saved HVAC feature (confirmed or placed by hand) is not listed, so a resolved vent is never
    /// offered twice, even when hvac-candidates.json could not be updated (spec §33, §166).
    public static func build(
        candidates: [HVACCandidate],
        context: RoomSpatialContext,
        annotations: RoomAnnotations,
        scorer: HVACCandidateScorer = HVACCandidateScorer(),
        locale: Locale = .current
    ) -> HVACCandidateList {
        let resolvedSpots = annotations.rejectedHVACCandidates.map(\.center.simd) + annotations.hvac.map(\.transform.position)
        let rows = candidates
            .filter { $0.status == .stable && isFinite($0) }
            .filter { candidate in
                !resolvedSpots.contains { simd_distance($0, candidate.center.simd) <= HVACDetectionConstants.rejectedSuppressionRadiusMeters }
            }
            .map { candidate -> HVACCandidateRow in
                let score = scorer.score(candidate, context: context)
                return HVACCandidateRow(
                    candidate: candidate,
                    score: score,
                    contextText: HVACCandidateText.context(score.surfaceContext),
                    sizeText: HVACCandidateText.size(widthMeters: Double(candidate.widthMeters), heightMeters: Double(candidate.heightMeters), locale: locale),
                    confidenceText: HVACCandidateText.confidence(score.level)
                )
            }
            .sorted(by: isListedBefore)
        return HVACCandidateList(
            likely: rows.filter { $0.score.level != .low },
            lessLikely: rows.filter { $0.score.level == .low }
        )
    }

    /// Best score first. Ties go to the candidate seen more often, then to the id, so the order
    /// never jumps around between two openings of the screen.
    private static func isListedBefore(_ a: HVACCandidateRow, _ b: HVACCandidateRow) -> Bool {
        if a.score.total != b.score.total { return a.score.total > b.score.total }
        if a.candidate.observationCount != b.candidate.observationCount {
            return a.candidate.observationCount > b.candidate.observationCount
        }
        return a.id.uuidString < b.id.uuidString
    }

    private static func isFinite(_ candidate: HVACCandidate) -> Bool {
        let vectors = [candidate.center.simd, candidate.normal.simd]
        return vectors.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
            && candidate.widthMeters.isFinite && candidate.heightMeters.isFinite
            && candidate.widthMeters > 0 && candidate.heightMeters > 0
    }
}

/// Every text of the HVAC candidate review screen. Spec texts are verbatim.
public enum HVACCandidateText {
    public struct Choice<Value: Sendable & Equatable>: Equatable, Sendable {
        public var title: String
        public var value: Value

        public init(title: String, value: Value) {
            self.title = title
            self.value = value
        }
    }

    public static let title = "HVAC Features"
    public static let confirmSheetTitle = "Confirm HVAC Feature"
    public static let manualNoteTitle = "Add an HVAC feature by hand"
    public static let errorTitle = "Something went wrong"
    public static let saveFailedMessage = "Couldn't save that change.\n\nYour project is still saved.\n\nTry again."
    public static let loadFailedMessage = "Couldn't load the HVAC candidates.\n\nYour project is still saved.\n\nYou can still add HVAC features by hand."
    public static let detectionStoppedMessage = "Automatic HVAC detection stopped. You can still add HVAC features by hand."
    public static let detectionPausedMessage = "Automatic detection is paused because saved annotations could not be read."
    // Spec §139, verbatim.
    public static let emptyTitle = "No HVAC features were detected automatically."
    public static let emptyMessage = "You can add them manually."
    public static let addFeature = "Add HVAC Feature"
    // Spec §36.
    public static let addMissedFeature = "Add Missed HVAC Feature"
    public static let lessLikelySection = "Less likely"
    public static let manualPlacementNote = "Use Annotate in AR to place a vent by hand."
    public static let alignmentWarning = "The room model may not line up with the camera view. Vent candidates from this scan may be in the wrong place."
    public static let confirmQuestion = "What is this?"
    public static let dischargeQuestion = "Approximate discharge pattern"

    public static let typeChoices: [Choice<HVACType>] = [
        Choice(title: "Supply", value: .supply),
        Choice(title: "Return", value: .returnAir),
        Choice(title: "Exhaust", value: .exhaust),
        Choice(title: "Unknown HVAC", value: .unknown),
    ]
    public static let defaultType = HVACType.unknown

    public static let dischargeChoices: [Choice<DischargePattern>] = [
        Choice(title: "Downward", value: .downward),
        Choice(title: "Four-way", value: .fourWay),
        Choice(title: "Linear / directional", value: .linear),
        Choice(title: "Custom", value: .custom),
        Choice(title: "Unknown", value: .unknown),
    ]
    public static let defaultDischargePattern = DischargePattern.unknown

    /// Spec §41: the discharge pattern is asked, and kept, only for supplies.
    public static func asksDischargePattern(for type: HVACType) -> Bool {
        type == .supply
    }

    public static func dischargePattern(for type: HVACType, chosen: DischargePattern) -> DischargePattern {
        asksDischargePattern(for: type) ? chosen : .unknown
    }

    public static func detectedCount(_ count: Int) -> String {
        "Possible features detected: \(count)"
    }

    public static func context(_ context: HVACSurfaceContext) -> String {
        switch context {
        case .ceiling: return "Ceiling"
        case .upperWall: return "Upper wall"
        case .lowerWall: return "Lower wall"
        case .floor: return "Floor"
        case .furnitureHeightSurface: return "Furniture height surface"
        case .unknown: return "Location unknown"
        }
    }

    /// Display only, so the device's decimal separator is used. Files always use "." (spec §80).
    public static func size(widthMeters: Double, heightMeters: Double, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let width = formatter.string(from: NSNumber(value: widthMeters)) ?? String(format: "%.2f", widthMeters)
        let height = formatter.string(from: NSNumber(value: heightMeters)) ?? String(format: "%.2f", heightMeters)
        return "Approx. \(width) × \(height) m"
    }

    /// Spec §31: a level, never a number.
    public static func confidence(_ level: HVACConfidenceLevel) -> String {
        "Candidate confidence: \(level.rawValue)"
    }
}
