import Foundation
import simd

/// Clusters a stream of `HVACWorldObservation`s into stable candidates (spec §32, §33): the same
/// vent seen across many frames should become one candidate, not one per frame. A live scan can
/// last many minutes at roughly 2 observations per second per visible rectangle, and noise can
/// create many short-lived candidates, so every candidate is kept as O(1)-per-ingest running sums
/// rather than a replayed history, and the number of unconfirmed candidates is bounded. Only the
/// public `HVACCandidate` summary of a cluster is ever exposed; the running sums stay private.
public struct HVACCandidateTracker: Sendable {
    /// cos(mergeNormalAngleDegrees), computed once so merging a normal never needs a runtime
    /// trig call on the hot path. Derived from the constant (not hardcoded) so the two can never drift apart.
    private static let mergeNormalCosineThreshold: Float = cos(HVACDetectionConstants.mergeNormalAngleDegrees * .pi / 180)

    private struct Tracked {
        var id: UUID
        var observationCount: Int
        var centerSum: SIMD3<Float>
        var normalSum: SIMD3<Float>
        var widthSum: Float
        var heightSum: Float
        var planeFitErrorSum: Float
        var grilleScoreSum: Double
        var grilleScoreCount: Int
        /// Sum of the width directions, each brought in line with the sum before it was added.
        /// Zero while no observation had a usable direction.
        ///
        /// An observation without a direction says nothing about how it is turned. Its sizes are
        /// added as they came, also to a candidate that has a direction. The estimator leaves the
        /// direction out when the top and the bottom edge of the corners cancel each other: rare, but real.
        var widthDirectionSum: SIMD3<Float>
        /// Only the most recent `spreadWindowSize` centers, used solely for `positionSpread`.
        /// This bounds memory and per-ingest cost for a candidate seen thousands of times; it
        /// answers "has this candidate settled down recently", not "what was the largest spread
        /// ever seen across the candidate's whole lifetime".
        var centerWindow: [SIMD3<Float>]
        var firstSeen: TimeInterval
        var lastSeen: TimeInterval
        var status: HVACCandidateStatus

        var meanCenter: SIMD3<Float> {
            centerSum / Float(observationCount)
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
            return centerWindow.map { simd_distance($0, mean) }.max() ?? 0
        }

        /// Laid into the plane of the mean normal, because the single directions lie in the
        /// planes of their own observations, which differ a little.
        var meanWidthDirection: SIMD3<Float>? {
            InPlaneDirection.unit(widthDirectionSum, inPlaneWithNormal: meanNormal)
        }

        /// The observation as this candidate sees it: its direction brought in line with the
        /// candidate's, and its sizes along the candidate's width and height.
        ///
        /// An observation that called the other edge of the vent its width has its two sizes
        /// exchanged too. Taken as they came, a 0.6 x 0.4 m vent seen from two sides would
        /// average to 0.5 x 0.5 m, and a 0.6 x 0.3 m vent would not even be taken for the same
        /// vent. Both the comparison and the averaging therefore go through here.
        func inOwnOrientation(_ observation: HVACWorldObservation) -> (width: Float, height: Float, direction: SIMD3<Float>?) {
            guard let direction = Tracked.usableWidthDirection(of: observation) else {
                return (observation.widthMeters, observation.heightMeters, nil)
            }
            let aligned = InPlaneDirection.align(direction, normal: observation.normal, to: widthDirectionSum)
            if aligned.sidesAreExchanged {
                return (observation.heightMeters, observation.widthMeters, aligned.direction)
            }
            return (observation.widthMeters, observation.heightMeters, aligned.direction)
        }

        mutating func absorb(_ observation: HVACWorldObservation) {
            let own = inOwnOrientation(observation)
            if let direction = own.direction {
                widthDirectionSum += direction
            }

            observationCount += 1
            centerSum += observation.center
            normalSum += observation.normal
            widthSum += own.width
            heightSum += own.height
            planeFitErrorSum += observation.planeFitErrorMeters
            if let grilleScore = observation.grilleScore {
                grilleScoreSum += grilleScore
                grilleScoreCount += 1
            }

            centerWindow.append(observation.center)
            if centerWindow.count > HVACDetectionConstants.spreadWindowSize {
                centerWindow.removeFirst()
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
                status: status,
                widthDirection: meanWidthDirection.map(CodableVector3.init)
            )
        }

        /// Nil for a direction that is missing, not finite, or has no part in the plane. Such a
        /// direction is left out, and the rest of the observation still counts.
        static func usableWidthDirection(of observation: HVACWorldObservation) -> SIMD3<Float>? {
            guard let direction = observation.widthDirection else { return nil }
            return InPlaneDirection.unit(direction, inPlaneWithNormal: observation.normal)
        }
    }

    private var tracked: [Tracked] = []
    /// Resolved spots: rejected candidates and HVAC features that already exist (confirmed or
    /// placed by hand). An observation near one is dropped, so a resolved vent never comes back
    /// as a new candidate (spec §33, §166).
    private var suppressedCenters: [SIMD3<Float>] = []

    /// `suppressedCenters`: positions of the room's saved HVAC annotations, so a vent that is
    /// already recorded is not suggested again.
    public init(rejected: [RejectedHVACCandidate] = [], suppressedCenters: [SIMD3<Float>] = []) {
        for center in rejected.map(\.center.simd) + suppressedCenters {
            suppress(center: center)
        }
    }

    /// Ignores future observations within `rejectedSuppressionRadiusMeters` of `center`, also for
    /// a spot this tracker never tracked (for example a candidate carried over from the file).
    public mutating func suppress(center: SIMD3<Float>) {
        guard center.x.isFinite, center.y.isFinite, center.z.isFinite else { return }
        suppressedCenters.append(center)
    }

    public mutating func ingest(_ observation: HVACWorldObservation) {
        // Degenerate geometry should never crash the tracker (Review Focus 3); an observation
        // that is not finite cannot usefully be clustered or averaged, so it is dropped.
        guard isFinite(observation) else { return }

        let isNearResolvedSpot = suppressedCenters.contains {
            simd_distance(observation.center, $0) <= HVACDetectionConstants.rejectedSuppressionRadiusMeters
        }
        if isNearResolvedSpot { return }

        for index in tracked.indices where matches(observation, tracked[index]) {
            tracked[index].absorb(observation)
            return
        }

        tracked.append(Tracked(
            id: UUID(),
            observationCount: 1,
            centerSum: observation.center,
            normalSum: observation.normal,
            widthSum: observation.widthMeters,
            heightSum: observation.heightMeters,
            planeFitErrorSum: observation.planeFitErrorMeters,
            grilleScoreSum: observation.grilleScore ?? 0,
            grilleScoreCount: observation.grilleScore == nil ? 0 : 1,
            widthDirectionSum: Tracked.usableWidthDirection(of: observation) ?? .zero,
            centerWindow: [observation.center],
            firstSeen: observation.timestamp,
            lastSeen: observation.timestamp,
            status: .tracking
        ))

        enforceTrackingCandidateCap()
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
        suppress(center: candidate.meanCenter)
        return rejectedCandidate
    }

    /// Drops a candidate that was just confirmed as a real HVAC annotation. Its spot is
    /// suppressed, so the same vent is not tracked again and offered a second time.
    public mutating func remove(candidateID: UUID) {
        guard let index = tracked.firstIndex(where: { $0.id == candidateID }) else { return }
        suppress(center: tracked.remove(at: index).meanCenter)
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

    /// Test-only introspection of the bounded spread window's actual size for a candidate. Not
    /// part of the Shared Contract's public API: it exists so a test can prove the window really
    /// stays bounded across thousands of observations, without exposing tracker internals publicly.
    internal func spreadWindowCount(forCandidateID id: UUID) -> Int? {
        tracked.first(where: { $0.id == id })?.centerWindow.count
    }

    /// An observation merges into an existing candidate when its center is close, its normal
    /// points nearly the same way, and neither side has grown or shrunk by more than the
    /// allowed ratio; otherwise it is a different vent (spec §33). The sides are compared in the
    /// candidate's own orientation, so the same vent seen a quarter turn apart is one vent.
    private func matches(_ observation: HVACWorldObservation, _ candidate: Tracked) -> Bool {
        guard simd_distance(observation.center, candidate.meanCenter) <= HVACDetectionConstants.mergeDistanceMeters else {
            return false
        }

        let lengthProduct = simd_length(observation.normal) * simd_length(candidate.meanNormal)
        guard lengthProduct > .ulpOfOne else { return false }
        let cosine = simd_dot(observation.normal, candidate.meanNormal) / lengthProduct
        guard cosine >= Self.mergeNormalCosineThreshold else { return false }

        let own = candidate.inOwnOrientation(observation)
        guard withinSizeRatio(own.width, candidate.meanWidth),
              withinSizeRatio(own.height, candidate.meanHeight) else {
            return false
        }

        return true
    }

    private func withinSizeRatio(_ a: Float, _ b: Float) -> Bool {
        guard a > 0, b > 0 else { return false }
        let ratio = a >= b ? a / b : b / a
        return ratio <= HVACDetectionConstants.mergeSizeRatioLimit
    }

    /// Keeps the number of unconfirmed candidates bounded so a long, noisy scan cannot grow
    /// memory without limit. Only ever needs to drop at most one entry, since `ingest` appends
    /// at most one new candidate per call. Stable candidates are never counted or dropped here.
    private mutating func enforceTrackingCandidateCap() {
        let trackingIndices = tracked.indices.filter { tracked[$0].status == .tracking }
        guard trackingIndices.count > HVACDetectionConstants.maximumTrackingCandidates else { return }
        if let oldestIndex = trackingIndices.min(by: { tracked[$0].lastSeen < tracked[$1].lastSeen }) {
            tracked.remove(at: oldestIndex)
        }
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
