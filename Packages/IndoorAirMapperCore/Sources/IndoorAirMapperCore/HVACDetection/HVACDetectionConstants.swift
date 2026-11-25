import Foundation

/// Tunable thresholds for HVAC candidate detection (spec §145: magic numbers live in constants
/// enums, never inline). Every value here is a heuristic knob, not a measured physical constant.
/// Moving one changes how eagerly observations merge, when a candidate is trusted as stable, or
/// how the transparent 0...100 score adds up. None of this is a probability (spec §31).
public enum HVACDetectionConstants {
    public static let minimumStableObservations = 4
    public static let mergeDistanceMeters: Float = 0.20
    public static let mergeNormalAngleDegrees: Float = 25
    /// Task 87, review M1: two boxes of the vent model laid on a plane (`HVACBoxSource.detectorPlane`) join up to this
    /// far apart: one frame's box can lie on the plane its depth showed (a slanted face) and the next on its center
    /// hit (the floor's or the wall's plane), up to 50 degrees from it. A wall against the floor (90) stays apart.
    public static let planeBoxMergeNormalAngleDegrees: Float = 60
    /// Sides may differ by at most this factor before two observations are treated as different vents.
    public static let mergeSizeRatioLimit: Float = 2.0
    /// Above this spread, a candidate is still moving too much between observations to call stable (spec §32).
    public static let maximumPositionSpreadMeters: Float = 0.10
    public static let minimumPlausibleSideMeters: Float = 0.10
    public static let maximumPlausibleSideMeters: Float = 1.50
    public static let obviouslyTooSmallSideMeters: Float = 0.08
    public static let maximumPlaneFitErrorMeters: Float = 0.03
    public static let ceilingProximityMeters: Float = 0.30
    public static let highWallMinimumHeightMeters: Float = 1.80
    public static let highWallMinimumHeightFraction: Float = 0.60
    public static let floorProximityMeters: Float = 0.15
    public static let furnitureHeightRangeMeters: ClosedRange<Float> = 0.30...1.20
    /// Task 33b ruling, from the owner's own vents (4 of his 7 at the floor): a rectangle on the
    /// floor with a grille and the size of a floor register is not penalized for being on the
    /// floor. Floor tiles, mats, and rugs (no grille, or another size) still are.
    public static let floorRegisterLongerSideMeters: ClosedRange<Float> = 0.15...0.60
    public static let floorRegisterShorterSideMeters: ClosedRange<Float> = 0.05...0.35
    /// Task 36: 0.35, not 0.5. His real vents read 0.46, 0.37, and 0.59.
    public static let floorRegisterMinimumGrilleScore: Double = 0.35
    // Task 36, from the owner's two rooms of 2026-09-28: a vent is in a wall, in the floor, or in
    // the ceiling of the room model (`HVACCandidateRoomRules`).
    /// How near to a wall, the floor, or the ceiling a candidate's center must be.
    public static let roomSurfaceDistanceMeters: Float = 0.10
    /// How far the normal of a candidate at a wall or the ceiling may turn from that surface's.
    public static let roomSurfaceFacingDegrees: Float = 35
    /// Below this height the measured normal is not trusted: his floor registers read a normal y
    /// of 0.37 to 0.66. Such a candidate lies on the floor or on the foot of a wall.
    public static let floorNormalUntrustedHeightMeters: Float = 0.15
    /// Task 65 (review C, finding 4): a candidate whose normal points up, this near to the floor and
    /// `floorRegisterWallDistanceMeters` to a wall, is a floor register at the foot of the wall. It
    /// keeps the floor's direction, not the wall's: his register there was saved facing the room
    /// level, and the airflow threw it so.
    public static let floorRegisterHeightMeters: Float = 0.25
    public static let floorRegisterWallDistanceMeters: Float = 0.20
    /// "Points up": the measured normal's upward part. His floor registers read 0.37 to 0.66 (see
    /// above); a return at the foot of a wall seen from above reads about 0.3 and stays on the wall.
    public static let floorRegisterMinimumUpwardNormal: Float = 0.35
    /// Task b115, fix round 1: the four-corner sightings a candidate needs before their own mean facing decides its slant
    /// and its tilt, center hits left out. A plain minimum (one or two sightings can be a passing glance), not tuned to
    /// any room.
    public static let minimumCornerSightingsForFacing = 3
    /// A candidate this near to the box of a piece of furniture, or inside it, is on the furniture.
    public static let furnitureMarginMeters: Float = 0.05
    /// Task 67 (review C): a candidate on a wall, its normal within
    /// `behindFurnitureMaximumDegreesFromLevel` of level, whose center is within
    /// `behindFurnitureWallDistanceMeters` of a wall is not on the furniture even inside its box:
    /// the owner's low wall return behind his futon was set aside because RoomPlan's sofa box
    /// reaches the wall. The controller's numbers (2026-10-11), not a measurement.
    public static let behindFurnitureWallDistanceMeters: Float = 0.15
    public static let behindFurnitureMaximumDegreesFromLevel: Float = 20
    /// Room model objects that are not furniture: a vent can be in the wall beside them.
    public static let categoriesThatAreNotFurniture: Set<String> = ["stairs"]
    /// Smaller is out (an outlet, a knob). A floor register can be 0.05 m short, so only the longer side counts.
    public static let minimumLongerSideMeters: Float = 0.12
    /// The shortest floor register of task 33b is 0.05 m. Narrower is a cable, a crack, or an edge.
    public static let minimumShorterSideMeters: Float = 0.05
    /// Candidates this near to each other on the same surface are the same thing.
    public static let sameThingDistanceMeters: Float = 0.25
    /// The grille score counts by degree: nothing at the first, all points at the second.
    public static let grilleScoreForNoPoints: Double = 0.20
    public static let grilleScoreForAllPoints: Double = 0.50
    public static let grillePoints = 10
    /// The number of sightings counts by degree up to this many sightings.
    public static let sightingsForAllPoints = 30
    public static let sightingPoints = 15
    /// The first list shows at most this many candidates. The rest is under "Less likely".
    public static let maximumLikelyCandidates = 6
    /// A vent added by hand this near to a candidate the app saw is offered that candidate's
    /// picture and size.
    public static let seenCandidateSearchRadiusMeters: Float = 0.5
    /// Task 36, the size of a candidate. Sightings whose sides differ by at most this factor are
    /// of the same size.
    public static let sizeGroupRatioLimit: Float = 1.25
    /// A size seen at least this often counts: the largest such size is the candidate's.
    public static let minimumConsistentSizeSightings = 3
    /// How many sizes a candidate keeps apart.
    public static let maximumSizeGroups = 6
    /// A part lies inside the whole vent, give or take this much.
    public static let nestingToleranceMeters: Float = 0.03
    /// A part is at least a third of the whole along each side. His register's halves are about half.
    public static let nestingSideRatioLimit: Float = 3
    /// Task 40, parts that belong together (`HVACPartUnion`): the shorter sides agree within 30
    /// percent, the gaps are under 0.06 m, the long sides point the same way within 15 degrees,
    /// and the centers lie in one line (off it by at most a third of the shorter side) in one plane.
    public static let partShortSideRatioLimit: Float = 1.3
    public static let partMaximumGapMeters: Float = 0.06
    public static let partAxisAngleDegrees: Float = 15
    public static let partAcrossToleranceShare: Float = 1.0 / 3.0
    public static let partOffPlaneToleranceMeters: Float = 0.02
    /// Task 55 (review B, I1 and I2), THE CONTROLLER'S CHOICE: from this mean grille score on a
    /// candidate has grille structure. A tile without it is set aside only for a smaller candidate
    /// with it, and only parts with it join in a row past the size limit or at the size of a tile.
    public static let grilleStructureMinimumScore: Double = 0.3
    /// Sightings of one size whose centers lie this near each other are at one spot of a candidate.
    public static let partSpotRadiusMeters: Float = 0.04
    public static let maximumPartSpots = 6
    /// Task 55 (review B, I4), a choice: two spots of one size that overlap by more than this share
    /// of a part are one part seen at a drifted center. His register's halves overlap by about 0.1.
    public static let samePartOverlapShare: Float = 0.5
    /// Task 40, a picture is not a vent (`HVACThumbnailFacts`). Many colors take points away by
    /// degree: none at a colorfulness of 0.2, all 20 at 0.6. A frame around a colorful inside takes 10 more.
    public static let colorfulnessForNoPoints: Double = 0.2
    public static let colorfulnessForAllPoints: Double = 0.6
    public static let colorfulnessPoints = 20
    public static let framedPicturePoints = 10
    /// A frame's border differs this much in brightness (0...1) from the wall and from the inside.
    public static let frameBrightnessDifference: Double = 0.12
    /// And is of one brightness all around.
    public static let frameMaximumBrightnessSpread: Double = 0.1
    public static let thumbnailFactSamplesPerSide = 20
    /// Task 40, THE CONTROLLER'S CHOICE from common practice, not measured: grilles sit high or low
    /// in a wall. A candidate in a wall more than 0.5 m above the floor and more than 0.5 m under
    /// the ceiling loses 10 points, unless its grille score is 0.5 or more. It is not removed:
    /// vents at that height exist, and the answers of task 33 can outweigh it.
    public static let wallMiddleMarginMeters: Float = 0.5
    public static let wallMiddlePoints = 10
    public static let wallMiddleExemptGrilleScore: Double = 0.5
    public static let staleCandidateSeconds: TimeInterval = 10
    public static let rejectedSuppressionRadiusMeters: Float = 0.35
    /// Task 58: a suppressed spot this close to a candidate that is brought back is its own (the
    /// tracker's mean center and the shown center of one candidate), and is let go.
    public static let liftToleranceMeters: Float = 0.05
    public static let frameIntervalSeconds: TimeInterval = 0.5
    /// A detection that has not returned after this long is treated as hung: the pipeline stops
    /// and says so instead of silently skipping every later frame as busy. Measured detections
    /// take about 13 ms on an iPad Pro (2nd generation).
    public static let detectionTimeoutSeconds: TimeInterval = 5
    /// Audit PIPE-3: a picture's boxes are placed only within this many seconds of the picture (`HVACPipelinePolicy.isResultTooOld`).
    /// A plain limit, about 30 pictures: a detection takes tens of milliseconds.
    public static let maximumResultAgeSeconds: TimeInterval = 1
    public static let highConfidenceMinimumScore = 70
    public static let mediumConfidenceMinimumScore = 45
    /// How many of a candidate's most recent observation centers `positionSpreadMeters` is
    /// computed from. A long scan can feed a candidate thousands of observations, so the spread
    /// window is bounded rather than replaying full history on every ingest.
    public static let spreadWindowSize = 32
    /// Caps how many `.tracking` (not yet stable) candidates the tracker holds at once, so a
    /// noisy scan producing many single-frame candidates cannot grow memory without bound.
    /// Stable candidates are exempt: they already earned the user's trust.
    public static let maximumTrackingCandidates = 64
    /// A direction counts as lying in a plane only when at least this share of its length does
    /// (about 6 degrees off the normal). What is left of a direction that points almost along
    /// the normal is mostly noise, and turning a vent by it would look measured and mean nothing.
    public static let minimumInPlaneDirectionShare: Float = 0.1
}
