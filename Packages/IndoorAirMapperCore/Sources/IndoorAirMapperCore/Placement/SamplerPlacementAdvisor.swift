import Foundation
import simd

/// Suggests where to put an air sampler, from the scanned room and the marked vents alone.
///
/// Deterministic on purpose: the same room always gives the same suggestions, in the same order, with the same
/// IDs. A language model may later phrase the reasons, but it never chooses or moves a spot. Every suggestion is
/// advice ("estimated"), never an observation, and is never saved as an annotation by this code (spec §4, §176).
public enum SamplerPlacementAdvisor {
    public static func advise(
        roomID: UUID,
        geometry: RoomGeometry?,
        annotations: RoomAnnotations,
        airflow: AirflowEstimate?,
        samplerKind: String?,
        criteria: SamplerPlacementCriteria = .generalPractice,
        now: Date
    ) -> SamplerPlacementAdvice {
        guard let room = PlacementRoom(geometry: geometry, annotations: annotations, airflow: airflow) else {
            return SamplerPlacementAdvice(
                roomID: roomID,
                suggestions: [],
                summary: SamplerPlacementText.scanFirstSummary,
                notes: [SamplerPlacementText.scanFirstNote],
                rejections: [],
                criteria: criteria,
                generatedAt: now
            )
        }

        let intake = intakeHeightAboveSurface(samplerKind: samplerKind, criteria: criteria)
        let generated = PlacementCandidateGenerator.candidates(in: room, intakeAboveSurfaceMeters: intake.meters, criteria: criteria)
        var rejectionCounts: [PlacementRejectionKind: Int] = [:]
        generated.excludedObjects.forEach { rejectionCounts[$0, default: 0] += 1 }

        var accepted: [(candidate: PlacementCandidate, evaluation: PlacementEvaluation)] = []
        for candidate in generated.candidates {
            let rejections = PlacementRejectionRules.rejections(for: candidate, in: room, criteria: criteria)
            if rejections.isEmpty {
                accepted.append((candidate, PlacementScoring.evaluate(candidate, in: room, criteria: criteria)))
            } else {
                rejections.forEach { rejectionCounts[$0, default: 0] += 1 }
            }
        }

        let chosen = selectSpaced(accepted, criteria: criteria)
        let roomCautions = roomLevelCautions(room)
        let suggestions = chosen.map { entry in
            makeSuggestion(entry.candidate, entry.evaluation, roomID: roomID, room: room, roomCautions: roomCautions, intakeKnown: intake.isKnown, criteria: criteria)
        }
        let tallies = PlacementRejectionKind.allCases.compactMap { kind in
            rejectionCounts[kind].map { PlacementRejectionTally(kind: kind, count: $0) }
        }
        let usableSurfaceExisted = generated.candidates.contains { !$0.requiresStand }
        return SamplerPlacementAdvice(
            roomID: roomID,
            suggestions: suggestions,
            summary: SamplerPlacementText.summary(suggestions: suggestions, rejections: tallies, hasAnyVent: room.hasAnyVent, usableSurfaceExisted: usableSurfaceExisted),
            notes: SamplerPlacementText.notes(roomCautions: roomCautions, room: room, samplerKindKnown: intake.isKnown, suggestions: suggestions, rejections: tallies),
            rejections: tallies,
            criteria: criteria,
            generatedAt: now
        )
    }

    /// The intake height above the supporting surface for this sampler type. An unknown type is taken to have its
    /// intake at the surface itself: the conservative assumption, since it never makes a surface look better.
    static func intakeHeightAboveSurface(samplerKind: String?, criteria: SamplerPlacementCriteria) -> (meters: Double, isKnown: Bool) {
        guard let samplerKind else { return (0, false) }
        let wanted = samplerKind.lowercased()
        let match = criteria.intakeHeightAboveSurfaceMeters.value
            .sorted { $0.key < $1.key }
            .first { $0.key.lowercased() == wanted }
        guard let match, match.value.isFinite, match.value >= 0 else { return (0, false) }
        return (match.value, true)
    }

    /// Best score first, then position, so equal scores still come out in a fixed order. Each pick must be at least
    /// the minimum spacing from the ones already chosen, so the suggestions are genuinely different spots.
    private static func selectSpaced(
        _ accepted: [(candidate: PlacementCandidate, evaluation: PlacementEvaluation)],
        criteria: SamplerPlacementCriteria
    ) -> [(candidate: PlacementCandidate, evaluation: PlacementEvaluation)] {
        let ordered = accepted.sorted { lhs, rhs in
            if lhs.evaluation.score != rhs.evaluation.score { return lhs.evaluation.score > rhs.evaluation.score }
            let a = lhs.candidate.position
            let b = rhs.candidate.position
            if a.x != b.x { return a.x < b.x }
            if a.z != b.z { return a.z < b.z }
            return a.y < b.y
        }
        let spacing = Float(criteria.minimumSpacingBetweenSuggestionsMeters.value)
        let limit = max(criteria.maximumSuggestions.value, 0)
        var chosen: [(candidate: PlacementCandidate, evaluation: PlacementEvaluation)] = []
        for entry in ordered where chosen.count < limit {
            if chosen.allSatisfy({ simd_distance($0.candidate.position, entry.candidate.position) >= spacing }) {
                chosen.append(entry)
            }
        }
        return chosen
    }

    /// Cautions that apply to every spot in the room, in a fixed order.
    private static func roomLevelCautions(_ room: PlacementRoom) -> [PlacementCaution] {
        var cautions: [PlacementCaution] = []
        if !room.hasAnyVent {
            cautions.append(.noVentsMarked)
        } else {
            if room.supplies.isEmpty { cautions.append(.noSupplyMarked) }
            if room.sinks.isEmpty { cautions.append(.noReturnMarked) }
            if !room.supplies.isEmpty, !room.sinks.isEmpty, room.sinkStreamlines.isEmpty { cautions.append(.noAirflowEstimate) }
        }
        if room.footprint?.isEstimatedFromWalls == true { cautions.append(.roomOutlineEstimated) }
        return cautions
    }

    private static func makeSuggestion(
        _ candidate: PlacementCandidate,
        _ evaluation: PlacementEvaluation,
        roomID: UUID,
        room: PlacementRoom,
        roomCautions: [PlacementCaution],
        intakeKnown: Bool,
        criteria: SamplerPlacementCriteria
    ) -> SamplerPlacementSuggestion {
        var cautions = roomCautions
        let preferred = criteria.preferredHeightRangeMeters.value
        if candidate.heightAboveFloorMeters < preferred.lowerBound { cautions.append(.belowBreathingZone) }
        if candidate.heightAboveFloorMeters > preferred.upperBound { cautions.append(.aboveBreathingZone) }
        if candidate.requiresStand {
            cautions.append(.requiresStand)
        } else {
            cautions.append(intakeKnown ? .intakeHeightEstimated : .samplerTypeUnknown)
        }

        var level = HVACConfidenceLevel(
            placementScore: evaluation.score,
            high: criteria.highLevelMinimumScore.value,
            medium: criteria.mediumLevelMinimumScore.value
        )
        // Without a marked supply the most important hazard (supply air short-circuiting the sampler) was never
        // checked, so no spot can honestly be called a strong choice.
        if room.supplies.isEmpty, level == .high { level = .medium }

        let reasons = evaluation.reasons
        var suggestion = SamplerPlacementSuggestion(
            id: deterministicID(roomID: roomID, position: candidate.position),
            position: CodableVector3(candidate.position),
            supportingObjectID: candidate.supportingObject?.id,
            supportingObjectCategory: candidate.supportingObject?.category,
            requiresStand: candidate.requiresStand,
            heightAboveFloorMeters: candidate.heightAboveFloorMeters,
            level: level,
            reasons: reasons,
            cautions: cautions,
            headline: "",
            details: [],
            provenance: SuggestionProvenance(criteriaName: criteria.name, criteriaVersion: criteria.version)
        )
        suggestion.headline = SamplerPlacementText.headline(for: suggestion)
        suggestion.details = SamplerPlacementText.details(for: suggestion)
        return suggestion
    }

    /// A name-based (version 8 layout) UUID from the room and the position rounded to millimeters. Two 64-bit
    /// FNV-1a hashes with different offsets fill the 16 bytes. Not cryptographic; it only has to be repeatable.
    static func deterministicID(roomID: UUID, position: SIMD3<Float>) -> UUID {
        let millimeters = [position.x, position.y, position.z].map { Int(($0 * 1000).rounded()) }
        let key = "\(roomID.uuidString)|\(millimeters[0])|\(millimeters[1])|\(millimeters[2])"
        func fnv1a(_ offset: UInt64) -> UInt64 {
            key.utf8.reduce(offset) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
        }
        let high = fnv1a(0xCBF2_9CE4_8422_2325)
        let low = fnv1a(0x84222325CBF29CE4)
        var bytes = (0..<8).map { UInt8(truncatingIfNeeded: high >> (56 - 8 * $0)) }
            + (0..<8).map { UInt8(truncatingIfNeeded: low >> (56 - 8 * $0)) }
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

extension HVACConfidenceLevel {
    /// Placement has its own thresholds in the criteria, separate from the vent detection thresholds.
    init(placementScore: Double, high: Double, medium: Double) {
        if placementScore >= high {
            self = .high
        } else if placementScore >= medium {
            self = .medium
        } else {
            self = .low
        }
    }
}
