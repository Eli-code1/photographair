import Foundation
import simd

/// Clusters a stream of `HVACWorldObservation`s into stable candidates (spec §32, §33): the same
/// vent seen across many frames should become one candidate, not one per frame. All the running
/// sums needed for the means and the position spread live here, privately; `HVACCandidate` only
/// ever exposes the public summary of a cluster, never the raw observation history.
public struct HVACCandidateTracker: Sendable {
    /// cos(25 degrees), computed once so merging a normal never needs a runtime trig call.
    private static let mergeNormalCosineThreshold: Float = 0.9063078

    private struct Tracked {
        var id: UUID
        var centers: [SIMD3<Float>]
        var normalSum: SIMD3<Float>
        var widthSum: Float
        var heightSum: Float
        var planeFitErrorSum: Float
        var grilleScoreSum: Double
        var grilleScoreCount: Int
        var firstSeen: TimeInterval
        var lastSeen: TimeInterval
        var status: HVACCandidateStatus

        var observationCount: Int { centers.count }

        var meanCenter: SIMD3<Float> {
            centers.reduce(SIMD3<Float>.zero, +) / Float(centers.count)
        }

        /// Falls back to the accumulated (unnormalized) sum's direction only in the degenerate
        /// case where it is itself effectively zero; the merge angle check keeps this from
        /// mattering for any candidate built from real observations.
        var meanNormal: SIMD3<Float> {
            let length = simd_length(normalSum)
            return length > .ulpOfOne ? normalSum / length : SIMD3<Float>(0, 0, 1)
        }

        var meanWidth: Float { widthSum / Float(observationCount) }
        var meanHeight: Float { heightSum / Float(observationCount) }
        var meanPlaneFitError: Float { planeFitErrorSum / Float(observationCount) }
        var meanGrilleScore: Double? {
            grilleScoreCount > 0 ? grilleScoreSum / Double(grilleScoreCount) : nil
        }

        var positionSpread: Float {
            let mean = meanCenter
            return centers.map { simd_distance($0, mean) }.max() ?? 0
        }

        mutating func absorb(_ observation: HVACWorldObservation) {
            centers.append(observation.center)
            normalSum += observation.normal
            widthSum += observation.widthMeters
            heightSum += observation.heightMeters
            planeFitErrorSum += observation.planeFitErrorMeters
            if let grilleScore = observation.grilleScore {
                grilleScoreSum += grilleScore
                grilleScoreCount += 1
            }
            firstSeen = min(firstSeen, observation.timestamp)
            lastSeen = max(lastSeen, observation.timestamp)

            // Stability is a one-way door (spec §32): once a candidate has earned enough tightly
            // clustered observations it stays stable, so the review UI never flickers a feature
            // back to "still tracking" because one later frame briefly widened the spread.
            if status != .stable,
               observationCount >= HVACDetectionConstants.minimumStableObservations,
               positionSpread <= HVACDetectionConstants.maximumPositionSpreadMeters {
                status = .stable
            }
        }

        func toCandidate() -> HVACCandidate {
            HVACCandidate(
                id: id,
                center: CodableVector3(meanCenter),
                normal: CodableVector3(meanNormal),
                widthMeters: meanWidth,
                heightMeters: meanHeight,
                observationCount: observationCount,
                positionSpreadMeters: positionSpread,
                meanPlaneFitErrorMeters: meanPlaneFitError,
                meanGrilleScore: meanGrilleScore,
                firstSeen: firstSeen,
                lastSeen: lastSeen,
                status: status
            )
        }
    }

    private var tracked: [Tracked] = []
    private var rejected: [RejectedHVACCandidate]

    public init(rejected: [RejectedHVACCandidate] = []) {
        self.rejected = rejected
    }

    public mutating func ingest(_ observation: HVACWorldObservation) {
        // Degenerate geometry should never crash the tracker (Review Focus 3); an observation
        // that is not finite cannot usefully be clustered or averaged, so it is dropped.
        guard isFinite(observation) else { return }

        let isNearRejectedSpot = rejected.contains {
            simd_distance(observation.center, $0.center.simd) <= HVACDetectionConstants.rejectedSuppressionRadiusMeters
        }
        if isNearRejectedSpot { return }

        for index in tracked.indices where matches(observation, tracked[index]) {
            tracked[index].absorb(observation)
            return
        }

        tracked.append(Tracked(
            id: UUID(),
            centers: [observation.center],
            normalSum: observation.normal,
            widthSum: observation.widthMeters,
            heightSum: observation.heightMeters,
            planeFitErrorSum: observation.planeFitErrorMeters,
            grilleScoreSum: observation.grilleScore ?? 0,
            grilleScoreCount: observation.grilleScore == nil ? 0 : 1,
            firstSeen: observation.timestamp,
            lastSeen: observation.timestamp,
            status: .tracking
        ))
    }

    /// Removes the candidate and remembers its spot so future observations there are ignored
    /// (spec §32 "Rejected-candidate handling"). Returns nil if the ID does not match a tracked candidate.
    public mutating func reject(candidateID: UUID, at date: Date) -> RejectedHVACCandidate? {
        guard let index = tracked.firstIndex(where: { $0.id == candidateID }) else { return nil }
        let candidate = tracked.remove(at: index)
        let rejectedCandidate = RejectedHVACCandidate(
            center: CodableVector3(candidate.meanCenter),
            widthMeters: Double(candidate.meanWidth),
            heightMeters: Double(candidate.meanHeight),
            rejectedAt: date
        )
        rejected.append(rejectedCandidate)
        return rejectedCandidate
    }

    /// Drops a candidate without recording a rejection, for the case where it was just confirmed
    /// as a real HVAC annotation and no longer needs to be tracked as a candidate.
    public mutating func remove(candidateID: UUID) {
        tracked.removeAll { $0.id == candidateID }
    }

    /// Removes candidates still only `.tracking` that have not been seen recently. Stable
    /// candidates are kept regardless of age, since they already earned the user's trust.
    public mutating func pruneStale(now: TimeInterval) {
        tracked.removeAll {
            $0.status == .tracking && (now - $0.lastSeen) >= HVACDetectionConstants.staleCandidateSeconds
        }
    }

    public var candidates: [HVACCandidate] {
        tracked.map { $0.toCandidate() }
    }

    public var stableCandidates: [HVACCandidate] {
        candidates.filter { $0.status == .stable }
    }

    /// An observation merges into an existing candidate when its center is close, its normal
    /// points nearly the same way, and neither side has grown or shrunk by more than the
    /// allowed ratio; otherwise it is a different vent (spec §33).
    private func matches(_ observation: HVACWorldObservation, _ candidate: Tracked) -> Bool {
        guard simd_distance(observation.center, candidate.meanCenter) <= HVACDetectionConstants.mergeDistanceMeters else {
            return false
        }

        let lengthProduct = simd_length(observation.normal) * simd_length(candidate.meanNormal)
        guard lengthProduct > .ulpOfOne else { return false }
        let cosine = simd_dot(observation.normal, candidate.meanNormal) / lengthProduct
        guard cosine >= Self.mergeNormalCosineThreshold else { return false }

        guard withinSizeRatio(observation.widthMeters, candidate.meanWidth),
              withinSizeRatio(observation.heightMeters, candidate.meanHeight) else {
            return false
        }

        return true
    }

    private func withinSizeRatio(_ a: Float, _ b: Float) -> Bool {
        guard a > 0, b > 0 else { return false }
        let ratio = a >= b ? a / b : b / a
        return ratio <= HVACDetectionConstants.mergeSizeRatioLimit
    }

    private func isFinite(_ observation: HVACWorldObservation) -> Bool {
        let vectorsFinite = [observation.center, observation.normal].allSatisfy {
            $0.x.isFinite && $0.y.isFinite && $0.z.isFinite
        }
        let scalarsFinite = observation.widthMeters.isFinite
            && observation.heightMeters.isFinite
            && observation.planeFitErrorMeters.isFinite
            && observation.visionConfidence.isFinite
            && (observation.grilleScore?.isFinite ?? true)
            && observation.timestamp.isFinite
        return vectorsFinite && scalarsFinite
    }
}
