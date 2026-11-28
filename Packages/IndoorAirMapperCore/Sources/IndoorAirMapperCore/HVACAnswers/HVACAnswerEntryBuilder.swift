import Foundation
import simd

/// Builds the answer entries (Task 33) from what the screens have when the user answers.
public enum HVACAnswerEntryBuilder {
    /// Bug hunt 10: `duringScan` for a vent kept from a mark answered in the chooser during the scan.
    public static func confirmed(_ candidate: HVACCandidate, score: HVACCandidateScore, type: HVACType, context: RoomSpatialContext, projectID: UUID, roomID: UUID, date: Date, duringScan: Bool = false) -> HVACAnswerEntry {
        var facts = facts(of: candidate, surface: score.surfaceContext, context: context)
        facts.answeredDuringScan = duringScan
        return HVACAnswerEntry(
            date: date, projectID: projectID, roomID: roomID, outcome: .confirmed, assignedType: type,
            facts: facts, candidateID: candidate.id
        )
    }

    /// `duringScan`: task 58, the X on the candidate's outline during the scan.
    public static func rejected(_ candidate: HVACCandidate, score: HVACCandidateScore, context: RoomSpatialContext, projectID: UUID, roomID: UUID, date: Date, duringScan: Bool = false) -> HVACAnswerEntry {
        var facts = facts(of: candidate, surface: score.surfaceContext, context: context)
        facts.answeredDuringScan = duringScan
        return HVACAnswerEntry(
            date: date, projectID: projectID, roomID: roomID, outcome: .rejected, assignedType: nil,
            facts: facts, candidateID: candidate.id
        )
    }

    /// "Bring Back": the user took back the rejection of `candidateID`.
    public static func rejectionTakenBack(rejected facts: HVACAnswerFacts, candidateID: UUID, projectID: UUID, roomID: UUID, date: Date) -> HVACAnswerEntry {
        // Task 41: no reference, so no print.
        var facts = facts
        facts.featurePrint = nil
        return HVACAnswerEntry(date: date, projectID: projectID, roomID: roomID, outcome: .rejectionTakenBack, assignedType: nil, facts: facts, candidateID: candidateID)
    }

    /// `candidates`: every candidate of the room the app knows, of any status, also those never
    /// shown. The nearest within `handAddedMatchRadiusMeters` gives the values and says why it had
    /// not been offered; without one, the vent's own place and size are kept and the detection
    /// never saw it. Task 142: with `rules`, each is scored and its facts recorded at its own floor and ceiling, as the
    /// list scores it (`HVACCandidateRoomRules.scoringContext(for:otherwise:)`).
    public static func addedByHand(
        _ vent: HVACAnnotation,
        candidates: [HVACCandidate],
        annotations: RoomAnnotations,
        context roomContext: RoomSpatialContext,
        rules: HVACCandidateRoomRules? = nil,
        roomScanCompletedAt: Date? = nil,
        scorer: HVACCandidateScorer = HVACCandidateScorer(),
        projectID: UUID,
        roomID: UUID,
        date: Date
    ) -> HVACAnswerEntry {
        func heights(_ candidate: HVACCandidate) -> RoomSpatialContext {
            rules?.scoringContext(for: candidate, otherwise: roomContext) ?? roomContext
        }
        let position = vent.transform.position
        let nearest = candidates
            .map { (candidate: $0, distance: simd_distance($0.center.simd, position)) }
            .filter { $0.distance.isFinite && $0.distance <= HVACAnswerLearningConstants.handAddedMatchRadiusMeters }
            .min { $0.distance < $1.distance }?
            .candidate
        guard let nearest else {
            let own = ventAsCandidate(vent)
            let context = heights(own)
            return HVACAnswerEntry(
                date: date, projectID: projectID, roomID: roomID, outcome: .addedByHand, assignedType: vent.type,
                facts: HVACAnswerFacts(
                    surfaceContext: scorer.score(own, context: context).surfaceContext,
                    heightAboveFloorMeters: context.floorY.map { Double(position.y - $0) },
                    widthMeters: vent.widthMeters,
                    heightMeters: vent.heightMeters
                ),
                hiddenReason: .neverSeen
            )
        }
        let context = heights(nearest)
        let score = scorer.score(nearest, context: context)
        // Task 41: the nearest candidate need not be the vent (a part, a tile), so its print is no reference.
        var nearestFacts = facts(of: nearest, surface: score.surfaceContext, context: context)
        nearestFacts.featurePrint = nil
        // Audit VENT-9: the room rules' own reason, when they had set it aside.
        nearestFacts.setAsideReason = nearest.status == .seenNotShown ? nearest.setAsideReason : nil
        return HVACAnswerEntry(
            date: date, projectID: projectID, roomID: roomID, outcome: .addedByHand, assignedType: vent.type,
            facts: nearestFacts, candidateID: nearest.id,
            hiddenReason: reason(for: nearest, score: score, annotations: annotations, roomScanCompletedAt: roomScanCompletedAt)
        )
    }

    public static func facts(of candidate: HVACCandidate, surface: HVACSurfaceContext, context: RoomSpatialContext) -> HVACAnswerFacts {
        var facts = HVACAnswerFacts(
            surfaceContext: surface,
            heightAboveFloorMeters: context.floorY.map { Double(candidate.center.y - $0) },
            widthMeters: Double(candidate.widthMeters),
            heightMeters: Double(candidate.heightMeters),
            grilleScore: candidate.meanGrilleScore,
            observationCount: candidate.observationCount,
            positionSpreadMeters: Double(candidate.positionSpreadMeters),
            planeFitErrorMeters: Double(candidate.meanPlaneFitErrorMeters)
        )
        facts.colorfulness = candidate.colorfulness
        facts.hasFrame = candidate.hasFrame
        facts.visionLabels = candidate.visionLabels
        facts.featurePrint = candidate.featurePrint
        facts.ventLook = candidate.ventLook
        facts.shape = candidate.shape
        facts.source = candidate.source
        facts.seenByDetector = candidate.seenByDetector
        facts.detectorConfidence = candidate.detectorConfidence
        facts.boxSource = candidate.boxSource
        return facts
    }

    /// The same rules, in the same order, as the review list: rejected before, not stable yet, too
    /// small, scored low or unsteady. Anything else was offered.
    static func reason(for candidate: HVACCandidate, score: HVACCandidateScore, annotations: RoomAnnotations, roomScanCompletedAt: Date?) -> HVACAnswerHiddenReason {
        if HVACRoomMemory.rejection(near: candidate, in: annotations, roomScanCompletedAt: roomScanCompletedAt) != nil { return .rejectedBefore }
        // Audit VENT-9: a candidate the room rules set aside was never offered.
        if candidate.status == .seenNotShown, let setAside = candidate.setAsideReason {
            switch setAside {
            case .tooSmall: return .tooSmall
            case .notSeenEnough: return .tooFewSightings
            default: return .scoredLow
            }
        }
        if candidate.status != .stable { return .tooFewSightings }
        if min(candidate.widthMeters, candidate.heightMeters) < HVACDetectionConstants.obviouslyTooSmallSideMeters { return .tooSmall }
        if score.level == .low || candidate.positionSpreadMeters > HVACDetectionConstants.maximumPositionSpreadMeters { return .scoredLow }
        return .wasOffered
    }

    /// A vent placed by hand, seen as a candidate, only to find its surface.
    static func ventAsCandidate(_ vent: HVACAnnotation) -> HVACCandidate {
        let matrix = vent.transform.simdMatrix
        let zAxis = SIMD3<Float>(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z)
        let normal = vent.surfaceNormal?.simd ?? zAxis
        return HVACCandidate(
            center: CodableVector3(vent.transform.position),
            normal: CodableVector3(normal),
            widthMeters: Float(vent.widthMeters ?? 0),
            heightMeters: Float(vent.heightMeters ?? 0),
            observationCount: 0,
            positionSpreadMeters: 0,
            meanPlaneFitErrorMeters: 0,
            firstSeen: 0,
            lastSeen: 0,
            status: .tracking
        )
    }
}

/// What the room remembers (Task 33): a candidate is the same thing as a rejected one when it is
/// within `roomMemoryRadiusMeters` and faces within `roomMemoryFacingDegrees` of it, and the same
/// as a saved vent when it is within `roomMemoryRadiusMeters` of it. Only records of the same scan
/// (the same coordinate frame) are compared: after a rescan with a new frame the positions mean
/// other places, and nothing is remembered from the scan before.
public enum HVACRoomMemory {
    private static let facingCosine = cos(HVACAnswerLearningConstants.roomMemoryFacingDegrees * .pi / 180)

    public static func rejection(near candidate: HVACCandidate, in annotations: RoomAnnotations, roomScanCompletedAt: Date?) -> RejectedHVACCandidate? {
        annotations.rejectedHVACCandidates
            .filter { $0.isComparable(withScanCompletedAt: roomScanCompletedAt) }
            .filter { isSameThing(candidate, as: $0) }
            .min { simd_distance($0.center.simd, candidate.center.simd) < simd_distance($1.center.simd, candidate.center.simd) }
    }

    public static func isNearSavedVent(_ candidate: HVACCandidate, in annotations: RoomAnnotations) -> Bool {
        // Bug hunt 3: the same thing as the saved vent, not just near it.
        annotations.hvac.contains { HVACResolvedSpot(vent: $0).isSameThing(as: candidate, within: HVACAnswerLearningConstants.roomMemoryRadiusMeters) }
    }

    static func isSameThing(_ candidate: HVACCandidate, as rejected: RejectedHVACCandidate) -> Bool {
        guard simd_distance(rejected.center.simd, candidate.center.simd) <= HVACAnswerLearningConstants.roomMemoryRadiusMeters else { return false }
        // Older records have no normal: which way they faced is not known, so the place decides.
        guard let normal = rejected.normal?.simd else { return true }
        let lengths = simd_length(normal) * simd_length(candidate.normal.simd)
        guard lengths > .ulpOfOne else { return true }
        return simd_dot(normal, candidate.normal.simd) / lengths >= facingCosine
    }
}
