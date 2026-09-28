import Foundation
import simd

extension HVACCandidateTracker {
    /// The running sums of one candidate and the means they give.
    struct Tracked {
        var id: UUID
        var observationCount: Int
        var centerSum: SIMD3<Float>
        var normalSum: SIMD3<Float>
        /// Sums of the sides of the observations that count for the size, `sizeCount` of them:
        /// those with a direction, or all of them while the candidate has no direction at all.
        var widthSum: Float
        var heightSum: Float
        var sizeCount: Int
        var planeFitErrorSum: Float
        var grilleScoreSum: Double
        var grilleScoreCount: Int
        /// Sum of the width directions, each brought in line with the sum before it was added.
        /// Zero while no observation had a usable direction.
        ///
        /// An observation without a direction does not say which of its two sides lies along
        /// the width, so its sides count for the size only while no observation had a direction.
        /// The first one that has a direction starts the sums of the sides again, and from then
        /// on only observations with a direction are added to them. The estimator leaves the
        /// direction out when the top and the bottom edge of the corners cancel each other:
        /// rare, but real.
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

        var meanWidth: Float { widthSum / Float(sizeCount) }
        var meanHeight: Float { heightSum / Float(sizeCount) }

        /// False while no observation had a usable direction.
        var hasDirection: Bool { simd_length_squared(widthDirectionSum) > 0 }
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

        /// The candidate that a first observation starts.
        init(id: UUID, first observation: HVACWorldObservation) {
            self.id = id
            observationCount = 1
            centerSum = observation.center
            normalSum = observation.normal
            widthSum = observation.widthMeters
            heightSum = observation.heightMeters
            sizeCount = 1
            planeFitErrorSum = observation.planeFitErrorMeters
            grilleScoreSum = observation.grilleScore ?? 0
            grilleScoreCount = observation.grilleScore == nil ? 0 : 1
            widthDirectionSum = Tracked.usableWidthDirection(of: observation) ?? .zero
            centerWindow = [observation.center]
            firstSeen = observation.timestamp
            lastSeen = observation.timestamp
            status = .tracking
        }

        mutating func absorb(_ observation: HVACWorldObservation) {
            let own = inOwnOrientation(observation)
            if let direction = own.direction {
                if !hasDirection {
                    // The sides so far came without a direction. They may be the other way around.
                    widthSum = 0
                    heightSum = 0
                    sizeCount = 0
                }
                widthDirectionSum += direction
                widthSum += own.width
                heightSum += own.height
                sizeCount += 1
            } else if !hasDirection {
                widthSum += own.width
                heightSum += own.height
                sizeCount += 1
            }

            observationCount += 1
            centerSum += observation.center
            normalSum += observation.normal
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
