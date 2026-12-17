import Foundation
import simd

extension HVACCandidateTracker {
    /// Task 36: the sightings of one size of a candidate. The camera often sees parts of a vent
    /// (the slat groups of a floor register) as rectangles of their own; each size seen gets its
    /// own sums, so the whole vent is not lost in the mean of its parts.
    struct SizeGroup {
        var widthSum: Float
        var heightSum: Float
        var centerSum: SIMD3<Float>
        var count: Int
        /// The most recent centers of this size, for the spread.
        var centerWindow: [SIMD3<Float>]
        var lastSeen: TimeInterval
        /// Task 40: where sightings of this size were, as sums per spot. The groups of slats of one
        /// register are seen at two or three spots in a row.
        var spots: [(centerSum: SIMD3<Float>, count: Int)]

        init(width: Float, height: Float, center: SIMD3<Float>, at timestamp: TimeInterval) {
            widthSum = width
            heightSum = height
            centerSum = center
            count = 1
            centerWindow = [center]
            lastSeen = timestamp
            spots = [(center, 1)]
        }

        var width: Float { widthSum / Float(count) }
        var height: Float { heightSum / Float(count) }
        var center: SIMD3<Float> { centerSum / Float(count) }
        var spread: Float {
            let mean = center
            return centerWindow.map { simd_distance($0, mean) }.max() ?? 0
        }

        func fits(width: Float, height: Float) -> Bool {
            Self.within(width, self.width) && Self.within(height, self.height)
        }

        mutating func add(width: Float, height: Float, center: SIMD3<Float>, at timestamp: TimeInterval) {
            widthSum += width
            heightSum += height
            centerSum += center
            count += 1
            centerWindow.append(center)
            if centerWindow.count > HVACDetectionConstants.spreadWindowSize { centerWindow.removeFirst() }
            lastSeen = max(lastSeen, timestamp)
            addToSpots(center)
        }

        private mutating func addToSpots(_ center: SIMD3<Float>) {
            let nearest = spots.indices.min { simd_distance(spotCenter($0), center) < simd_distance(spotCenter($1), center) }
            if let nearest, simd_distance(spotCenter(nearest), center) <= HVACDetectionConstants.partSpotRadiusMeters {
                spots[nearest].centerSum += center
                spots[nearest].count += 1
                return
            }
            spots.append((center, 1))
            if spots.count > HVACDetectionConstants.maximumPartSpots,
               let weakest = spots.indices.dropLast().min(by: { spots[$0].count < spots[$1].count }) {
                spots.remove(at: weakest)
            }
        }

        func spotCenter(_ index: Int) -> SIMD3<Float> {
            spots[index].centerSum / Float(spots[index].count)
        }

        /// Task 40: the rectangle of this size at each spot seen often enough, joined where they
        /// lie in a row (`HVACPartUnion`). Nil when fewer than two spots were seen that often.
        func joinedSpots(normal: SIMD3<Float>, widthAxis: SIMD3<Float>) -> (center: SIMD3<Float>, width: Float, height: Float)? {
            let often = spots.indices.filter { spots[$0].count >= HVACDetectionConstants.minimumConsistentSizeSightings }
            guard often.count > 1, simd_length(widthAxis) > .ulpOfOne else { return nil }
            let heightAxis = simd_normalize(simd_cross(normal, widthAxis))
            let widthIsLonger = width >= height
            let parts = often.map { index in
                HVACRectanglePart(
                    center: spotCenter(index), normal: normal, longAxis: widthIsLonger ? widthAxis : heightAxis,
                    longSide: max(width, height), shortSide: min(width, height), weight: spots[index].count
                )
            }
            guard let heaviest = parts.indices.max(by: { parts[$0].weight < parts[$1].weight }),
                  let group = HVACPartUnion.groups(parts, canJoin: { !HVACPartUnion.overlapsMostly(parts[$0], parts[$1]) })
                    .first(where: { $0.contains(heaviest) }), group.count > 1 else { return nil }
            let union = HVACPartUnion.union(of: group.map { parts[$0] })
            return widthIsLonger
                ? (union.center, union.longSide, union.shortSide)
                : (union.center, union.shortSide, union.longSide)
        }

        private static func within(_ a: Float, _ b: Float) -> Bool {
            guard a > 0, b > 0 else { return false }
            return (a >= b ? a / b : b / a) <= HVACDetectionConstants.sizeGroupRatioLimit
        }
    }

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
        /// Task 36: the sizes seen, at most `maximumSizeGroups`, of the observations with a
        /// direction only. Empty while the candidate has no direction: the means count then.
        var sizeGroups: [SizeGroup]
        var firstSeen: TimeInterval
        var lastSeen: TimeInterval
        var status: HVACCandidateStatus
        /// Task 59: the search of the first sighting, kept.
        var source: HVACCandidateSource
        /// Task 59: the sightings that were boxes of the trained detector.
        var detectorSightings: Int
        /// Task 59: how often each shape other than a rectangle was seen, in the order first seen.
        /// At most the six labels of the six-shape model (builds 54 to 92); the model of build 93 on gives none.
        var shapeCounts: [(shape: HVACCandidateShape, count: Int)]
        /// Task 60: the best confidence of the detector's boxes; nil while it saw none.
        var bestDetectorConfidence: Float?
        /// Task 65: the detector's sightings whose corners came from a rectangle inside the box,
        /// and those laid on the plane of the box's center.
        var tightBoxSightings = 0
        var planeBoxSightings = 0
        /// Task b115, fix round 1: the normals of the four-corner sightings only (the rectangle search's own, and the
        /// detector's boxes that took a rectangle's corners), and how many.
        /// Task 87: and the detector's boxes whose facing the depth inside them measured, with their own count.
        var cornerNormalSum = SIMD3<Float>.zero
        var cornerSightings = 0
        var depthPlaneSightings = 0
        /// Audit VENT-3: true while every size in the sums came from a vent model box laid on a plane (a loose box
        /// around the vent). The first sighting with corners starts the sizes again; after it, loose boxes add none.
        var sizesFromLooseBoxesOnly = false

        /// A plane fit through four corners: a rectangle of the rectangle search, or a detector box that took one's
        /// corners. A detector box with no word on its corners is not.
        static func isMeasuredAtItsCorners(_ observation: HVACWorldObservation) -> Bool {
            switch observation.boxSource {
            case .rectangle: return true
            case .detectorPlane: return false
            case nil: return observation.source == .rectangle
            }
        }

        /// Task 87: a plane fit through four corners, or the plane the depth inside a detector box showed.
        static func measuresItsFacing(_ observation: HVACWorldObservation) -> Bool {
            isMeasuredAtItsCorners(observation) || observation.facingMeasuredByDepth
        }

        mutating func countCorners(of observation: HVACWorldObservation) {
            guard Self.measuresItsFacing(observation) else { return }
            cornerNormalSum += simd_length(observation.normal) > .ulpOfOne ? simd_normalize(observation.normal) : .zero
            cornerSightings += 1
            if observation.facingMeasuredByDepth { depthPlaneSightings += 1 }
        }

        /// Task 65: most of the detector's sightings; a tie goes to the tight corners. Nil while
        /// no sighting said where its box came from.
        var boxSource: HVACBoxSource? {
            guard tightBoxSightings + planeBoxSightings > 0 else { return nil }
            return planeBoxSightings > tightBoxSightings ? .detectorPlane : .rectangle
        }

        /// The shape seen most often, the first of those seen equally often; a rectangle when no
        /// sighting gave another shape.
        var shape: HVACCandidateShape {
            var best: (shape: HVACCandidateShape, count: Int)?
            for entry in shapeCounts where entry.count > (best?.count ?? 0) {
                best = entry
            }
            return best?.shape ?? .rectangle
        }

        mutating func countSourceAndShape(of observation: HVACWorldObservation) {
            switch observation.boxSource {
            case .rectangle: tightBoxSightings += 1
            case .detectorPlane: planeBoxSightings += 1
            case nil: break
            }
            if observation.source == .detector {
                detectorSightings += 1
                if observation.visionConfidence.isFinite {
                    bestDetectorConfidence = max(bestDetectorConfidence ?? observation.visionConfidence, observation.visionConfidence)
                }
            }
            guard observation.shape != .rectangle else { return }
            if let index = shapeCounts.firstIndex(where: { $0.shape == observation.shape }) {
                shapeCounts[index].count += 1
            } else {
                shapeCounts.append((observation.shape, 1))
            }
        }

        var meanCenter: SIMD3<Float> {
            centerSum / Float(observationCount)
        }

        /// Task 36: the largest rectangle seen consistently, that is at least
        /// `minimumConsistentSizeSightings` times. Nil while no size was seen that often: the
        /// means of all sightings are used then, as before.
        var largestConsistentSize: SizeGroup? {
            sizeGroups
                .filter { $0.count >= HVACDetectionConstants.minimumConsistentSizeSightings }
                .max { $0.width * $0.height < $1.width * $1.height }
        }

        /// Task 40: the largest consistent size, joined over the spots it was seen at when they lie
        /// in a row: a register seen only as its groups of slats has the size of the whole.
        var joinedRectangle: (center: SIMD3<Float>, width: Float, height: Float)? {
            guard let group = largestConsistentSize, let axis = meanWidthDirection else { return nil }
            return group.joinedSpots(normal: meanNormal, widthAxis: axis)
        }

        /// The center of the largest consistent rectangle: the parts of a vent lie around it.
        var representativeCenter: SIMD3<Float> { joinedRectangle?.center ?? largestConsistentSize?.center ?? meanCenter }

        /// Falls back to the accumulated (unnormalized) sum's direction only in the degenerate
        /// case where it is itself effectively zero; the merge angle check keeps this from
        /// mattering for any candidate built from real observations.
        var meanNormal: SIMD3<Float> {
            let length = simd_length(normalSum)
            return length > .ulpOfOne ? normalSum / length : SIMD3<Float>(0, 0, 1)
        }

        var meanWidth: Float { widthSum / Float(sizeCount) }
        var meanHeight: Float { heightSum / Float(sizeCount) }
        var representativeWidth: Float { joinedRectangle?.width ?? largestConsistentSize?.width ?? meanWidth }
        var representativeHeight: Float { joinedRectangle?.height ?? largestConsistentSize?.height ?? meanHeight }

        /// False while no observation had a usable direction.
        var hasDirection: Bool { simd_length_squared(widthDirectionSum) > 0 }
        var meanPlaneFitError: Float { planeFitErrorSum / Float(observationCount) }
        var meanGrilleScore: Double? {
            grilleScoreCount > 0 ? grilleScoreSum / Double(grilleScoreCount) : nil
        }

        /// Of the largest consistent rectangle when there is one: the centers of the parts of a
        /// vent wander within the vent, and that says nothing about whether the vent is steady.
        var positionSpread: Float {
            if let group = largestConsistentSize { return group.spread }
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
            // Without a direction nothing says which side is which, so only sightings with one
            // are grouped by size.
            sizeGroups = Tracked.usableWidthDirection(of: observation) == nil ? [] : [
                SizeGroup(width: observation.widthMeters, height: observation.heightMeters, center: observation.center, at: observation.timestamp),
            ]
            firstSeen = observation.timestamp
            lastSeen = observation.timestamp
            status = .tracking
            source = observation.source
            detectorSightings = 0
            shapeCounts = []
            bestDetectorConfidence = nil
            countSourceAndShape(of: observation)
            countCorners(of: observation)
            sizesFromLooseBoxesOnly = observation.boxSource == .detectorPlane
        }

        mutating func absorb(_ observation: HVACWorldObservation) {
            // Audit VENT-3: a loose box neither sets the size nor the turn of a vent measured at its corners.
            let isLooseBox = observation.boxSource == .detectorPlane
            if !isLooseBox, sizesFromLooseBoxesOnly {
                widthSum = 0
                heightSum = 0
                sizeCount = 0
                sizeGroups = []
                widthDirectionSum = .zero
                sizesFromLooseBoxesOnly = false
            }
            let countsForSize = !(isLooseBox && !sizesFromLooseBoxesOnly)
            let own = inOwnOrientation(observation)
            if !countsForSize {
                // The rest of the sighting counts below; its sides and turn don't.
            } else if let direction = own.direction {
                if !hasDirection {
                    // The sides so far came without a direction. They may be the other way around.
                    widthSum = 0
                    heightSum = 0
                    sizeCount = 0
                    sizeGroups = []
                }
                widthDirectionSum += direction
                widthSum += own.width
                heightSum += own.height
                sizeCount += 1
                addToSizeGroups(width: own.width, height: own.height, center: observation.center, at: observation.timestamp)
            } else if !hasDirection {
                widthSum += own.width
                heightSum += own.height
                sizeCount += 1
            }

            observationCount += 1
            countSourceAndShape(of: observation)
            countCorners(of: observation)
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

        /// Adds the sides to the group of their size, or starts one. Keeps at most
        /// `maximumSizeGroups`: the one seen least (the longest ago among equals) makes room.
        mutating func addToSizeGroups(width: Float, height: Float, center: SIMD3<Float>, at timestamp: TimeInterval) {
            if let index = sizeGroups.firstIndex(where: { $0.fits(width: width, height: height) }) {
                sizeGroups[index].add(width: width, height: height, center: center, at: timestamp)
                return
            }
            sizeGroups.append(SizeGroup(width: width, height: height, center: center, at: timestamp))
            if sizeGroups.count > HVACDetectionConstants.maximumSizeGroups,
               let weakest = sizeGroups.indices.dropLast().min(by: {
                   (sizeGroups[$0].count, sizeGroups[$0].lastSeen) < (sizeGroups[$1].count, sizeGroups[$1].lastSeen)
               }) {
                sizeGroups.remove(at: weakest)
            }
        }

        func toCandidate() -> HVACCandidate {
            var candidate = HVACCandidate(
                id: id,
                center: CodableVector3(representativeCenter),
                normal: CodableVector3(meanNormal),
                widthMeters: representativeWidth,
                heightMeters: representativeHeight,
                observationCount: observationCount,
                positionSpreadMeters: positionSpread,
                meanPlaneFitErrorMeters: meanPlaneFitError,
                meanGrilleScore: meanGrilleScore,
                firstSeen: firstSeen,
                lastSeen: lastSeen,
                status: status,
                widthDirection: meanWidthDirection.map(CodableVector3.init)
            )
            candidate.source = source
            candidate.seenByDetector = detectorSightings
            candidate.shape = shape
            candidate.detectorConfidence = bestDetectorConfidence.map { Double($0) }
            candidate.boxSource = boxSource
            // Task b111, fix round 1: written with the box source, 0 included.
            candidate.centerHitSightings = boxSource == nil ? nil : planeBoxSightings
            // Task b115, fix round 1: written only when a sighting was measured at its corners.
            if cornerSightings > 0, simd_length(cornerNormalSum) > .ulpOfOne {
                candidate.cornerNormal = CodableVector3(simd_normalize(cornerNormalSum))
                candidate.cornerSightings = cornerSightings
                // Fix round 2: the mean resultant length of the unit normals (each observation's normal is unit).
                candidate.cornerAgreement = Double(min(1, simd_length(cornerNormalSum) / Float(cornerSightings)))
                // Task 87: written only when one of them was a depth fit.
                candidate.depthPlaneSightings = depthPlaneSightings > 0 ? depthPlaneSightings : nil
            }
            return candidate
        }

        /// Nil for a direction that is missing, not finite, or has no part in the plane. Such a
        /// direction is left out, and the rest of the observation still counts.
        static func usableWidthDirection(of observation: HVACWorldObservation) -> SIMD3<Float>? {
            guard let direction = observation.widthDirection else { return nil }
            return InPlaneDirection.unit(direction, inPlaneWithNormal: observation.normal)
        }
    }
}
