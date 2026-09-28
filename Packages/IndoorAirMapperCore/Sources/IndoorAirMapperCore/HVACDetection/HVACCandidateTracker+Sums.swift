import Foundation
import simd

extension HVACCandidateTracker {
    /// The running sums of one candidate and the means they give.
    struct Tracked {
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
}
