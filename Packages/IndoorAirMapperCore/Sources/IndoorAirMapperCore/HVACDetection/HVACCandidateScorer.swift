import simd

/// Applies the transparent heuristic from the scoring table (spec §26 to §31, §104) to a
/// tracked candidate. This is advisory only: the result is shown to people as "low", "medium",
/// or "high" (spec §31), never as a percent or a probability, and the `components` dictionary
/// exists so a developer (or a curious user) can see exactly why a candidate scored the way it did.
public struct HVACCandidateScorer: Sendable {
    /// What was learned from the user's answers (Task 33). Nil, empty, or too few answers: the
    /// score is the fixed table's, exactly as before. The fixed table itself never changes.
    public let answers: HVACAnswerModel?

    public init(answers: HVACAnswerModel? = nil) {
        self.answers = answers
    }

    static let wallLikeMaximumRise = sin(HVACDetectionConstants.roomSurfaceFacingDegrees * .pi / 180)
    static let untrustedWallLikeMaximumRise: Float = 0.3

    public func score(_ candidate: HVACCandidate, context: RoomSpatialContext) -> HVACCandidateScore {
        var components: [String: Int] = ["rectangleDetection": 20]

        // Audit VENT-11: stability is a one way door in the tracker, and in the score too, so a few sightings that land
        // a little off don't take the points away and an outline doesn't go and come back.
        let isStable = candidate.status == .stable
            || (candidate.observationCount >= HVACDetectionConstants.minimumStableObservations
                && candidate.positionSpreadMeters <= HVACDetectionConstants.maximumPositionSpreadMeters)
        if isStable {
            components["stableOverTime"] = 15
        }
        // Task 36: a thing seen 100 times is more likely a vent than one seen 5 times.
        let seen = HVACDetectionConstants.sightingPoints * min(max(candidate.observationCount, 0), HVACDetectionConstants.sightingsForAllPoints)
            / HVACDetectionConstants.sightingsForAllPoints
        if seen > 0 {
            components["seenOften"] = seen
        }

        let surfaceContext = scoreLocation(candidate, context: context, into: &components)

        let sides = [candidate.widthMeters, candidate.heightMeters]
        let plausibleRange = HVACDetectionConstants.minimumPlausibleSideMeters...HVACDetectionConstants.maximumPlausibleSideMeters
        if sides.allSatisfy({ plausibleRange.contains($0) }) {
            components["plausibleDimensions"] = 10
        }

        let grille = Self.grillePoints(candidate.meanGrilleScore)
        if grille > 0 {
            components["grilleStructure"] = grille
        }

        // Task 40: a picture is not a vent. Many colors take points away by degree, and a frame
        // around a colorful inside more. One color with a frame (a grille's own frame) loses nothing.
        // Task 41: Apple's labels say the same thing better on blurred pictures. Both measure
        // whether it is a picture, so when both speak against it the larger counts, not the sum.
        let colors = Self.colorPoints(candidate.colorfulness)
        let framed = colors > 0 && candidate.hasFrame == true ? HVACDetectionConstants.framedPicturePoints : 0
        let labels = HVACPictureLook.pointsAgainst(candidate.visionLabels)
        if labels > 0, labels > colors + framed {
            components["looksLikePicture"] = -labels
        } else if colors > 0 {
            components["manyColors"] = -colors
            if framed > 0 {
                components["framedPicture"] = -framed
            }
        }

        // Task 52: how much the picture looks like an air vent to MobileCLIP, up to 25 for and 25
        // against. It is added to the rest: the labels and colors above still count, and nothing
        // is removed by it. Without a look (no picture, no model) the ranking is that of before.
        // Task b104: from build 88 no candidate gets a look; only one of an older file counts here.
        let look = HVACPictureLookScore.points(candidate.ventLook)
        if look != 0 {
            components["looksLikeAVent"] = look
        }

        // Task 60: the trained detector's best confidence, by degree, only for. A candidate it never
        // saw (the detector off, or a wall grille it misses) loses nothing. Task 67: nothing when
        // the look is against it (under `HVACDetectorSettings.minimumLookForPoints`).
        let detector = Self.detectorPoints(candidate.detectorConfidence, look: candidate.ventLook)
        if detector > 0 {
            components["ventDetector"] = detector
        }

        if candidate.meanPlaneFitErrorMeters <= HVACDetectionConstants.maximumPlaneFitErrorMeters {
            components["planeAgreement"] = 5
        }

        // A floor register can be 0.05 m short (task 33b); its short side is not "too small".
        if sides.contains(where: { $0 < HVACDetectionConstants.obviouslyTooSmallSideMeters }),
           !(surfaceContext == .floor && Self.isFloorRegister(candidate)) {
            components["tooSmall"] = -20
        }

        // Task 41, point 6: a tile of a suspended ceiling gets every point a ceiling vent gets.
        // Without a grille it is the tile around a vent, or no vent at all.
        let tile = surfaceContext == .ceiling ? HVACCeilingTile.points(candidate) : 0
        if tile > 0 {
            components["ceilingTile"] = -tile
        }

        if let answers {
            let longerSide = Double(max(candidate.widthMeters, candidate.heightMeters))
            let learned = answers.adjustment(surface: surfaceContext, longerSide: longerSide, grilleScore: candidate.meanGrilleScore)
            if learned != 0 {
                components["learnedFromAnswers"] = learned
            }
            // Task 41: how like the pictures of the answers this picture is. Silent with few.
            let likeness = answers.likeness.assess(candidate.featurePrint, candidateID: candidate.id).points
            if likeness != 0 {
                components["likenessToAnswers"] = likeness
            }
        }

        let rawTotal = components.values.reduce(0, +)
        let total = min(100, max(0, rawTotal))

        return HVACCandidateScore(total: total, level: HVACConfidenceLevel(score: total), surfaceContext: surfaceContext, components: components)
    }

    /// Task 36: nothing at `grilleScoreForNoPoints`, all points at `grilleScoreForAllPoints`,
    /// straight in between.
    static func grillePoints(_ grilleScore: Double?) -> Int {
        guard let grilleScore else { return 0 }
        return HVACPointsByDegree.points(
            grilleScore, none: HVACDetectionConstants.grilleScoreForNoPoints,
            all: HVACDetectionConstants.grilleScoreForAllPoints, points: HVACDetectionConstants.grillePoints
        )
    }

    /// Task 60: nothing at `HVACDetectorSettings.confidenceForNoPoints`, all points at
    /// `confidenceForAllPoints`, straight in between; nothing without a confidence.
    /// Task 67: nothing when a look exists and is under `minimumLookForPoints`.
    static func detectorPoints(_ confidence: Double?, look: Double? = nil) -> Int {
        guard let confidence else { return 0 }
        if let look, look.isFinite, look < HVACDetectorSettings.minimumLookForPoints { return 0 }
        return HVACPointsByDegree.points(
            confidence, none: HVACDetectorSettings.confidenceForNoPoints,
            all: HVACDetectorSettings.confidenceForAllPoints, points: HVACDetectorSettings.detectorPoints
        )
    }

    static func colorPoints(_ colorfulness: Double?) -> Int {
        guard let colorfulness else { return 0 }
        return HVACPointsByDegree.points(
            colorfulness, none: HVACDetectionConstants.colorfulnessForNoPoints,
            all: HVACDetectionConstants.colorfulnessForAllPoints, points: HVACDetectionConstants.colorfulnessPoints
        )
    }

    /// A grille, and a longer and shorter side in the ranges of a floor register.
    static func isFloorRegister(_ candidate: HVACCandidate) -> Bool {
        guard let grille = candidate.meanGrilleScore, grille >= HVACDetectionConstants.floorRegisterMinimumGrilleScore else { return false }
        let longer = max(candidate.widthMeters, candidate.heightMeters)
        let shorter = min(candidate.widthMeters, candidate.heightMeters)
        return HVACDetectionConstants.floorRegisterLongerSideMeters.contains(longer)
            && HVACDetectionConstants.floorRegisterShorterSideMeters.contains(shorter)
    }

    /// The four location-based factors all depend on knowing both the floor and the ceiling
    /// height (spec: "When floorY or ceilingY is nil the location factors score 0"), so they are
    /// scored together and none of them apply when either is missing.
    private func scoreLocation(
        _ candidate: HVACCandidate,
        context: RoomSpatialContext,
        into components: inout [String: Int]
    ) -> HVACSurfaceContext {
        guard let floorY = context.floorY, let ceilingY = context.ceilingY else {
            return .unknown
        }

        // A zero-length normal carries no orientation at all (for example a degenerate candidate
        // whose observations happened to cancel out). Without this guard, 0 falls inside the
        // wall-like Y range below and would be misread as a wall-facing surface.
        guard simd_length(candidate.normal.simd) > .ulpOfOne else {
            return .unknown
        }

        let normalY = candidate.normal.y
        let facesDown = normalY < -0.8
        let facesUp = normalY > 0.8
        // Audit VENT-10: as wall-like as the room rules keep a vent on its wall (`roomSurfaceFacingDegrees`, 35), so a
        // grille that reads a lean of 20 degrees is scored on the wall it is kept on. Review of task 96, L5: only for a
        // facing measured as a plane (`trustedFacing`); a raw facing of center hits keeps 0.3, since floor registers
        // read 0.37 to 0.66 there (`floorNormalUntrustedHeightMeters`).
        let isWallLike = abs(normalY) < (candidate.trustedFacing != nil ? Self.wallLikeMaximumRise : Self.untrustedWallLikeMaximumRise)

        let centerY = candidate.center.y
        let heightAboveFloor = centerY - floorY
        let roomHeight = ceilingY - floorY

        let isNearCeiling = abs(centerY - ceilingY) <= HVACDetectionConstants.ceilingProximityMeters
        let highWallThreshold = max(
            HVACDetectionConstants.highWallMinimumHeightMeters,
            HVACDetectionConstants.highWallMinimumHeightFraction * roomHeight
        )
        let isHighWall = heightAboveFloor >= highWallThreshold
        let isNearFloor = abs(centerY - floorY) <= HVACDetectionConstants.floorProximityMeters
        let isFurnitureHeight = HVACDetectionConstants.furnitureHeightRangeMeters.contains(heightAboveFloor)

        var surfaceContext: HVACSurfaceContext = .unknown

        if facesDown && isNearCeiling {
            components["ceilingLocation"] = 25
            surfaceContext = .ceiling
        }
        if isWallLike && isHighWall {
            components["highWallLocation"] = 15
        }
        // Task 40: grilles sit high or low in a wall (the controller's choice, see the constant).
        let margin = HVACDetectionConstants.wallMiddleMarginMeters
        if isWallLike, heightAboveFloor > margin, ceilingY - centerY > margin,
           (candidate.meanGrilleScore ?? 0) < HVACDetectionConstants.wallMiddleExemptGrilleScore {
            components["middleOfWall"] = -HVACDetectionConstants.wallMiddlePoints
        }
        // Task b115: a face low on a wall that slants up out of it (`SlantedWallFootVent`) keeps its measured facing,
        // and is scored as the floor register it was scored as before, when the room rules laid it on the floor. Fix
        // round 2 (review finding 4): the same test as rule 3b as far as the scorer can tell without the walls: its
        // facing is its agreeing four-corner facing, and it slants as 3b asks. A raw low reading is scored as before.
        let slantsUp = candidate.cornerFacing != nil && candidate.facesItsTrustedFacing && SlantedWallFootVent.slants(candidate.normal.simd)
        if (facesUp || slantsUp) && isNearFloor {
            components["onFloor"] = Self.isFloorRegister(candidate) ? 0 : -40
            surfaceContext = .floor
        }
        if facesUp && isFurnitureHeight {
            components["furnitureHeightSurface"] = -30
            surfaceContext = .furnitureHeightSurface
        }

        if surfaceContext == .unknown && isWallLike {
            surfaceContext = isHighWall ? .upperWall : .lowerWall
        }

        return surfaceContext
    }
}
