import Foundation
import simd

/// One stable candidate as the review screen shows it (spec §34).
public struct HVACCandidateRow: Identifiable, Equatable, Sendable {
    public var candidate: HVACCandidate
    public var score: HVACCandidateScore
    public var contextText: String
    public var sizeText: String
    public var confidenceText: String
    /// The candidate's number on this screen, in the list, the pictures, and the 3D view.
    public var number: Int
    /// For example "Position was unsteady". Nil when there is nothing to add.
    public var note: String?
    /// "About 2.4 m above the floor". Nil when the room has no floor height.
    public var heightText: String?
    public var id: UUID { candidate.id }

    public init(candidate: HVACCandidate, score: HVACCandidateScore, contextText: String, sizeText: String, confidenceText: String, number: Int = 0, note: String? = nil, heightText: String? = nil) {
        self.candidate = candidate
        self.score = score
        self.contextText = contextText
        self.sizeText = sizeText
        self.confidenceText = confidenceText
        self.number = number
        self.note = note
        self.heightText = heightText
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

/// Numbers candidates in the order they first appear and keeps each number for as long as the
/// screen is open, so resolving candidate 2 does not turn candidate 3 into 2.
public struct HVACCandidateNumbering: Equatable, Sendable {
    private var numbers: [UUID: Int] = [:]
    private var next = 1

    public init() {}

    public mutating func assign(_ ids: [UUID]) {
        for id in ids where numbers[id] == nil {
            numbers[id] = next
            next += 1
        }
    }

    public func number(for id: UUID) -> Int? {
        numbers[id]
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
        var numbering = HVACCandidateNumbering()
        return build(candidates: candidates, context: context, annotations: annotations, numbering: &numbering, scorer: scorer, locale: locale)
    }

    /// Rules (Task 18, from the owner's real scans): a candidate with a side under
    /// `obviouslyTooSmallSideMeters` is not listed or counted; one whose position spread is above
    /// `maximumPositionSpreadMeters` goes to "Less likely" with a note, whatever its score (it stays
    /// stable in the tracker, because status is one-way); the main section lists ceiling
    /// candidates first, then upper wall, then the rest by score.
    public static func build(
        candidates: [HVACCandidate],
        context: RoomSpatialContext,
        annotations: RoomAnnotations,
        numbering: inout HVACCandidateNumbering,
        scorer: HVACCandidateScorer = HVACCandidateScorer(),
        locale: Locale = .current
    ) -> HVACCandidateList {
        let resolvedSpots = annotations.rejectedHVACCandidates.map(\.center.simd) + annotations.hvac.map(\.transform.position)
        let rows = candidates
            .filter { $0.status == .stable && isFinite($0) }
            .filter { min($0.widthMeters, $0.heightMeters) >= HVACDetectionConstants.obviouslyTooSmallSideMeters }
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
                    confidenceText: HVACCandidateText.confidence(score.level),
                    note: isUnsteady(candidate) ? HVACCandidateText.unsteadyNote : nil,
                    heightText: HVACCandidateText.heightAboveFloor(centerY: candidate.center.y, floorY: context.floorY, locale: locale)
                )
            }
            .sorted(by: isListedBefore)
        let isLessLikely: (HVACCandidateRow) -> Bool = { $0.score.level == .low || $0.note != nil }
        var likely = rows.filter { !isLessLikely($0) }.sorted {
            locationRank($0) != locationRank($1) ? locationRank($0) < locationRank($1) : isListedBefore($0, $1)
        }
        var lessLikely = rows.filter(isLessLikely)
        numbering.assign((likely + lessLikely).map(\.id))
        for index in likely.indices { likely[index].number = numbering.number(for: likely[index].id) ?? 0 }
        for index in lessLikely.indices { lessLikely[index].number = numbering.number(for: lessLikely[index].id) ?? 0 }
        return HVACCandidateList(likely: likely, lessLikely: lessLikely)
    }

    private static func isUnsteady(_ candidate: HVACCandidate) -> Bool {
        candidate.positionSpreadMeters > HVACDetectionConstants.maximumPositionSpreadMeters
    }

    /// Vents are mostly on ceilings and high on walls (spec §30). Within a rank the score decides.
    private static func locationRank(_ row: HVACCandidateRow) -> Int {
        switch row.score.surfaceContext {
        case .ceiling: return 0
        case .upperWall: return 1
        case .lowerWall, .floor, .furnitureHeightSurface, .unknown: return 2
        }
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
    public static let noPicture = "No picture was saved for this candidate."
    public static let showInRoom = "Show in Room"
    public static let unsteadyNote = "Position was unsteady"
    public static let roomViewTitle = "Candidates in the Room"
    public static let noRoomModel = "This room has no saved room model, so the candidates cannot be shown in 3D."

    public static func candidateTitle(_ number: Int) -> String {
        "Candidate \(number)"
    }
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
    /// Only points to Annotate in AR while that is offered, which is while the session holds the room.
    public static func manualPlacementNote(sessionHoldsRoom: Bool) -> String {
        sessionHoldsRoom ? "Use Annotate in AR to place a vent by hand." : "To place a vent by hand, use Review in 3D."
    }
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

    /// Below this a candidate is said to be at floor level rather than "0.0 m above".
    public static let floorLevelMeters: Float = 0.05

    /// Display only, one decimal, with the device's decimal separator. Nil without a floor height.
    public static func heightAboveFloor(centerY: Float, floorY: Float?, locale: Locale = .current) -> String? {
        guard let floorY, centerY.isFinite, floorY.isFinite else { return nil }
        let height = centerY - floorY
        guard height >= floorLevelMeters else { return "At floor level" }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        let text = formatter.string(from: NSNumber(value: Double(height))) ?? String(format: "%.1f", Double(height))
        return "About \(text) m above the floor"
    }

    /// Spec §31: a level, never a number.
    public static func confidence(_ level: HVACConfidenceLevel) -> String {
        "Candidate confidence: \(level.rawValue)"
    }
}
