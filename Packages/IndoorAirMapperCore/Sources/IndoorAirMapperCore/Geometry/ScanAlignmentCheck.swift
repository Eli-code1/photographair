import Foundation
import simd

/// Limits of the scan alignment check (spec §145).
public enum ScanAlignmentConstants {
    /// A sample agrees with the room model when it is at most this far from a scanned wall.
    /// LiDAR raycasts on a wall a few meters away are good to a few centimeters.
    public static let toleranceMeters: Double = 0.10
    /// Fewer usable samples than this say nothing either way.
    public static let minimumSampleCount = 8
    /// Samples on furniture with upright faces never agree, and neither do samples on walls
    /// that RoomPlan left out of its model. So a scan that lines up is far from 100 percent.
    /// Measured on the test device with samples on vertical surfaces only, 16 scans: in the 11
    /// scans that lined up, 24 to 40 percent of the samples agreed (16 to 27 samples). In the
    /// 5 scans whose model was turned by 76 to 81 degrees, none of 55 to 57 samples agreed.
    /// A limit of 30 percent called 5 of the 11 good scans suspect. 10 percent is less than half
    /// of the lowest good value and still far above what a turned scan reached.
    public static let minimumAgreeingFraction: Double = 0.1
    // The rule of version 2. Found in the field: a scan was called aligned with 9 of 34 wall
    // samples agreeing and a median distance of 0.997 m. "10 percent and 5 samples" let it
    // pass, and it lets a frame pass that is turned by 10 degrees about the user, because the
    // samples near the middle of every wall still agree. So:
    /// At least this share of the wall samples must lie on their walls, of all together and of
    /// every direction of walls by itself. One half, not more, because a real room has things
    /// in it that are not in the room model: in the owner's scans that lined up, 58 to 72
    /// percent agreed. A judgment, to be measured with samples from depth.
    public static let minimumAgreeingFractionPerDirection: Double = 0.5
    /// Whatever share agrees, a scan whose wall samples are this far from their walls in the
    /// median is never aligned.
    public static let largestMedianDistanceMeters: Double = 0.15
    /// Two directions of walls hold a position on the floor plan only when they are not
    /// nearly parallel.
    public static let minimumAngleBetweenDirectionsDegrees: Float = 45
    /// The position check passes with this share of the share that the scan's own check found.
    public static let positionCheckShareOfTheScan: Double = 0.8
    /// And with a median distance of at most the median of the scan plus this.
    public static let positionCheckMedianSlackMeters: Double = 0.05
    /// And it never asks for less than this share, of all together and of every direction. A
    /// scan that was continued with next to nothing on its walls must not make every frame pass.
    public static let positionCheckSmallestShare: Double = 0.25
    /// Goes up when the rule for "aligned" gets stricter. A result that was judged by an
    /// older rule is not trusted for placing without a position check.
    public static let ruleVersion = 2
    /// A share alone is not enough when there are few samples: one or two can agree by chance.
    /// The good scans had at least 16 agreeing samples.
    public static let minimumAgreeingCount = 5
    /// A sample counts as lying on a vertical surface when the normal of the surface is at most
    /// this far from horizontal.
    public static let verticalNormalLimitDegrees: Float = 30
    // The wall test judges every direction of walls by itself. Reason: a frame that is shifted
    // along one pair of walls keeps the samples of that pair on their walls. In a rectangular
    // room that is half of all wall samples, far above the share that good scans reach. Counted
    // together they hide the shift. The four values below are judgments, not measurements.
    /// A sample belongs to a direction of walls when its normal is at most this far from the
    /// normal of those walls, to either side.
    public static let parallelNormalLimitDegrees: Float = 30
    /// A direction with fewer samples than this is not judged: a few samples on a cabinet in
    /// front of a wall must not make a good scan suspect.
    public static let minimumSamplesPerDirection = 4
    /// And with less than this share of all wall samples. Walls that face each other are
    /// judged apart, so a few chair backs that face like a wall nobody looked at would
    /// otherwise stand for that wall.
    public static let minimumShareOfSamplesPerDirection: Double = 0.05
    /// A wall direction that fails is excused as cluttered only when at least this share of its
    /// own samples still lies on its walls. In a frame that is shifted along one axis, the
    /// samples of one of the two walls move into the room, and nothing of that wall lies on it
    /// any more. A wall with things in front of it still has its own samples on it. A quarter,
    /// as the least that a position check ever asks for. The owner's cluttered wall had 0.29.
    public static let minimumShareOfAClutteredDirection: Double = 0.25
    /// Task 125: in the check of a scan, a wall that fails reads like a wall with things in
    /// front of it only when at most this share of its samples that miss it lie behind it.
    /// Nothing real lies behind a wall but through glass, slats, an open door, or a recess. A
    /// frame that is shifted along the axis of the wall puts the surface of one of its two
    /// walls behind it, all of it beyond the tolerance. A quarter, a judgment, as the least
    /// share on a cluttered wall.
    public static let largestShareBehindOfAClutteredWall: Double = 0.25
    /// Task 125: in the check of a fresh scan, a wall sample that misses its wall by more than
    /// twice the tolerance (from the plane of the wall) and lies in the box of a piece of
    /// furniture of the room model, grown by the tolerance to the sides and below or up to this
    /// much over its top, lies on or in that furniture: pillows and a headboard over a bed, what
    /// stands on a desk or a cabinet. It is left out when the wall is judged, never from the
    /// counts that are stored. A judgment: a little of a wall right over the furniture is left
    /// out with them when the room model is off, and the rest of that wall still shows it.
    public static let furnitureHeadroomMeters: Float = 0.30
    /// Task 125: a pair of facing walls with things in front of both is excused only next to a
    /// clean wall at least this far from the pair's axis, so on the other axis of the room.
    /// 90 less `parallelNormalLimitDegrees`.
    public static let smallestAngleOfATurnGuardDegrees: Double = 60
    /// And only when that clean wall has at least this share of the wall samples: twice the least
    /// share of a direction that is judged, so a short wall (a bay, the side of a chimney breast)
    /// is no guard. A judgment.
    public static let smallestShareOfATurnGuard: Double = 0.10
    /// And only when the samples on the walls don't show a turn of more than this, the same on two
    /// axes. 2 degrees moves a point 3 m from the turn by the tolerance. A judgment.
    public static let largestTurnOfAnExcusedPairDegrees: Double = 2
    /// A turn is read from the samples that lie on the walls of one direction only when there
    /// are this many and they spread this far along the walls (one standard deviation).
    public static let minimumSamplesOfATurnFit = 8
    public static let smallestSpreadOfATurnFitMeters: Float = 0.25
    /// A wall sample whose ray meets the wall inside a door, a window, or an opening of the
    /// room model, or within this margin of one, says nothing about the wall and is left out.
    /// A door can sit back in its frame, stand open, or be glass. In the owner's room "Huddle"
    /// the surface inside a door lay 0.11 to 0.21 m behind the wall of the model (task 43).
    /// The margin takes the frame of the door and the error of RoomPlan's edges. A judgment.
    public static let openingMarginMeters: Float = 0.10
    /// A door, a window, or an opening belongs to a wall when its plane lies this close to the
    /// plane of the wall and faces the same way within `parallelNormalLimitDegrees`.
    public static let openingPlaneDistanceMeters: Float = 0.3
    /// So many samples of a judged direction must lie on its walls, and the share above too.
    public static let minimumAgreeingPerDirection = 2
    /// A position on the floor plan has two directions to be wrong in, so walls of at least two
    /// directions are needed to confirm it.
    public static let minimumWallDirections = 2
    /// A sample counts as lying on a surface that faces up when its normal is at most this far
    /// from straight up.
    public static let upFacingNormalLimitDegrees: Float = 30
    /// The floor that the camera finds must be at the height of the floor of the room model,
    /// give or take this much. LiDAR finds a floor a few meters away to about 2 cm.
    public static let floorToleranceMeters: Double = 0.05
    /// Fewer samples on the floor than this say nothing about its height. In the field a
    /// floor was called 0.20 m off from 7 samples, in a room where every wall agreed.
    public static let minimumFloorSampleCount = 20
    /// Under what is taken for the floor there may lie this share of its samples at most, or
    /// `ignoredLowestSamples` when that is more. With more under it, it is not known what the
    /// floor is.
    public static let largestShareUnderTheFloor: Double = 0.1
    /// In a position check the floor must lie this close to where the check of the scan found
    /// it, after a scan whose floor agreed with the room model.
    public static let positionCheckFloorLimitMeters: Double = 0.05
    /// The same after a scan whose floor did not agree with the room model: a floor that the
    /// depth sensor reads badly. On the owner's glossy floor two scans of one room gave 0.202
    /// and 0.357 m, which is 0.155 m apart. The limit is wider than that, and narrower than
    /// the shift in height that was found in the field (0.46 m).
    public static let positionCheckFloorLimitWhereTheFloorReadsBadlyMeters: Double = 0.20
    /// Samples that face up and lie within this distance of the lowest ones are the floor.
    /// Table tops, shelves, and seats face up too, but they are higher.
    public static let floorBandMeters: Float = 0.10
    /// So many of the lowest samples may be stray points below the floor.
    public static let ignoredLowestSamples = 2
    /// Samples are taken all through a capture, so walls seen during the walk are represented.
    public static let secondsBetweenSamplesDuringCapture: TimeInterval = 2
    /// So many samples of a capture are kept at most: the samples of four minutes, all of
    /// them. It was 200 while every sample cost a raycast. A sample from depth costs a few
    /// numbers, and 200 are too few: every wall direction is judged by itself, a direction
    /// then had about 40 samples, and a share of 59 percent read anything from 45 to 73.
    public static let maximumSamplesDuringCapture = 12_000
    /// Samples are never taken less often than this, however long the capture runs, so what
    /// the capture screen says about walls and floor keeps up with what the user does.
    public static let longestSecondsBetweenSamples: TimeInterval = 2
    /// However much else was seen, at least this many samples of the floor and of every
    /// direction of walls are kept, when that many were seen.
    public static let keptMinimumFloorSamples = 30
    public static let keptMinimumPerWallDirection = 12
    /// Of what stands upright and is not furniture of the room model, at most this share may
    /// face no wall of the room model. More means the room is seen at an angle to its model.
    public static let largestShareFacingNoWall: Double = 0.5
    /// Thinning waits until there are this many more than the maximum, so that it does not
    /// run with every batch. So up to the maximum plus this are kept, plus the least that is
    /// kept of every kind.
    public static let thinningSlack = 3_000
    /// Walls are kept apart by the way they face, in steps of this many degrees.
    public static let bucketStepDegrees: Float = 30
}

/// What the wall samples must reach for "aligned". The floor and the two directions of walls
/// are asked for whatever the rule.
public struct ScanAlignmentRule: Equatable, Sendable {
    /// A sample agrees when it lies at most this far from its wall.
    public var toleranceMeters: Double
    /// At least this share of the wall samples must agree, of all together and of every
    /// direction of walls.
    public var minimumShare: Double
    /// The median distance of the wall samples from their walls may be at most this.
    public var largestMedianMeters: Double

    /// The share that is asked of a wall direction where it differs from `minimumShare`.
    public var directionShares: [DirectionShare]
    /// True when the check cannot pass without the floor. The check of a scan judges the
    /// floor when it was seen, and goes by the walls when it was not. A position check asks
    /// whether the frame is still the one of the scan. In the field it was 0.46 m lower after
    /// an interruption, and walls cannot show that. So a position check needs the floor.
    public var needsTheFloor: Bool
    /// For a position check: the height at which the check of the scan found the floor, over
    /// the floor of the room model. The floor of a position check is compared with this. Nil
    /// when the scan has no floor that was judged: then the floor says nothing.
    public var floorOfTheScanMeters: Double?
    /// For a position check: the check of the scan saw a level under the floor it found, with
    /// at least `minimumFloorSampleCount` samples (steps going down, a sunken area, reflections
    /// in a glossy floor). Then the floor of a position check is the level at the floor of the
    /// scan whenever that level was seen, whatever lies lower (task 91).
    public var floorOfTheScanHasALevelUnderIt: Bool
    /// Task 125: true for the check of a fresh scan only. Then a wall is judged without its
    /// samples that lie on or in the furniture of the room model (`furnitureHeadroomMeters`).
    /// The counts that are stored, and every position check and check after a correction, keep
    /// them: those compare with the stored counts of the scan.
    public var leavesOutWhatLiesOnFurniture: Bool

    public struct DirectionShare: Equatable, Sendable {
        /// The way the walls of the direction face, as `ScanAlignmentDirection.facingDegrees`.
        public var facingDegrees: Double
        public var minimumShare: Double

        public init(facingDegrees: Double, minimumShare: Double) {
            self.facingDegrees = facingDegrees
            self.minimumShare = minimumShare
        }
    }

    public init(
        toleranceMeters: Double,
        minimumShare: Double,
        largestMedianMeters: Double,
        directionShares: [DirectionShare] = [],
        needsTheFloor: Bool = false,
        floorOfTheScanMeters: Double? = nil,
        floorOfTheScanHasALevelUnderIt: Bool = false,
        leavesOutWhatLiesOnFurniture: Bool = false
    ) {
        self.leavesOutWhatLiesOnFurniture = leavesOutWhatLiesOnFurniture
        self.toleranceMeters = toleranceMeters
        self.minimumShare = minimumShare
        self.largestMedianMeters = largestMedianMeters
        self.directionShares = directionShares
        self.needsTheFloor = needsTheFloor
        self.floorOfTheScanMeters = floorOfTheScanMeters
        self.floorOfTheScanHasALevelUnderIt = floorOfTheScanHasALevelUnderIt
    }

    /// Where the check of a scan found the floor, for the position checks that follow it.
    /// Nil when its floor was not judged, or was judged from fewer samples than are asked
    /// for today. A file of an earlier version has the distance from the floor of the room
    /// model without its side. Within the tolerance the side does not matter. Beyond it the
    /// floor cannot be compared.
    ///
    /// Task 91: a file whose floor was taken from a level under the floor of the room model
    /// while at least `minimumFloorSampleCount` samples lay at the floor of the room model
    /// (written before task 91, steps going down taken for the floor) has its floor at the
    /// floor of the room model: 0.
    static func floorOfTheScan(_ scan: ScanAlignmentResult?) -> Double? {
        guard let scan, ScanAlignmentCheck.floorCountsToday(scan), let distance = scan.floorOffsetMeters else { return nil }
        if ScanAlignmentCheck.floorWasTakenFromALevelUnderIt(scan) {
            return 0
        }
        if let found = scan.floorFoundMeters, found.isFinite {
            return found
        }
        return distance <= ScanAlignmentConstants.floorToleranceMeters ? 0 : nil
    }

    /// Whether the check of a scan saw a level under the floor it found (task 91).
    static func floorOfTheScanHasALevelUnderIt(_ scan: ScanAlignmentResult?) -> Bool {
        guard let scan, floorOfTheScan(scan) != nil else { return false }
        // Review finding 6: from the check's own word, not from `underFloorSampleCount`, which also counts stray points
        // under a large floor.
        return scan.floorHasALevelUnderIt == true || ScanAlignmentCheck.floorWasTakenFromALevelUnderIt(scan)
    }

    /// How far the floor of a position check may lie from the floor of the scan.
    var floorLimitMeters: Double {
        guard let floorOfTheScanMeters, abs(floorOfTheScanMeters) > ScanAlignmentConstants.floorToleranceMeters else {
            return ScanAlignmentConstants.positionCheckFloorLimitMeters
        }
        return ScanAlignmentConstants.positionCheckFloorLimitWhereTheFloorReadsBadlyMeters
    }

    /// The share that is asked of the walls that face this way: the share of the nearest
    /// direction that has one of its own, else the share for all together.
    public func minimumShare(facingDegrees: Double) -> Double {
        let sameDirection = Double(ScanAlignmentConstants.parallelNormalLimitDegrees) / 2
        let nearest = directionShares
            .map { (share: $0.minimumShare, apart: RoomModelPlanes.degreesBetween($0.facingDegrees, facingDegrees)) }
            .filter { $0.apart <= sameDirection }
            .min { $0.apart < $1.apart }
        return nearest?.share ?? minimumShare
    }

    /// What a position check asks for where the scan reached `share`: 0.8 times that, never
    /// more than the fixed rule, never less than a quarter.
    static func positionCheckShare(whereTheScanHad share: Double) -> Double {
        max(
            ScanAlignmentConstants.positionCheckSmallestShare,
            min(ScanAlignmentConstants.minimumAgreeingFractionPerDirection, ScanAlignmentConstants.positionCheckShareOfTheScan * share)
        )
    }

    /// The rule for the check of a scan.
    public static let ofToday = ScanAlignmentRule(
        toleranceMeters: ScanAlignmentConstants.toleranceMeters,
        minimumShare: ScanAlignmentConstants.minimumAgreeingFractionPerDirection,
        largestMedianMeters: ScanAlignmentConstants.largestMedianDistanceMeters,
        leavesOutWhatLiesOnFurniture: true
    )

    /// The fixed rule for a position check: the numbers of the rule for a scan, and the floor
    /// must have been seen.
    public static let fixedForAPositionCheck = ScanAlignmentRule(
        toleranceMeters: ofToday.toleranceMeters,
        minimumShare: ofToday.minimumShare,
        largestMedianMeters: ofToday.largestMedianMeters,
        needsTheFloor: true
    )

    /// The rule for the check that follows a correction of the frame: the strict rule of the
    /// estimate. A looser rule would confirm whatever the estimate came to.
    public static let afterACorrection = ScanAlignmentRule(
        toleranceMeters: Double(FrameCorrectionConstants.residualLimitMeters),
        minimumShare: Double(FrameCorrectionConstants.minimumShareWithinResidual),
        largestMedianMeters: Double(FrameCorrectionConstants.residualLimitMeters),
        needsTheFloor: true
    )

    /// Task 110, fault 4 of review 5: the rule after a correction compared with what the scan's
    /// own check found, as the position check is. Within 5 cm as before, but the share is 0.8
    /// times the scan's (at most 0.8, at least a quarter; every direction with its own share of
    /// the scan where the scan has one), and the median may be the scan's median and 2 cm (at
    /// least 5 cm). In a room with shelves along its walls the scan itself had about half of its
    /// samples on its walls, and 80 percent of everything could never be reached. Without the
    /// scan's numbers the fixed strict rule stays (`afterACorrection`).
    public static func afterACorrection(after scan: ScanAlignmentResult?) -> ScanAlignmentRule {
        guard let share = FrameCorrectionEstimator.scanShare(scan), let scan,
              let median = scan.medianDistanceMeters, median.isFinite else {
            var fixed = afterACorrection
            fixed.floorOfTheScanMeters = floorOfTheScan(scan)
            fixed.floorOfTheScanHasALevelUnderIt = floorOfTheScanHasALevelUnderIt(scan)
            return fixed
        }
        let residual = Double(FrameCorrectionConstants.residualLimitMeters)
        return ScanAlignmentRule(
            toleranceMeters: residual,
            minimumShare: Double(FrameCorrectionConstants.requiredShare(whereTheScanHad: share)),
            largestMedianMeters: max(residual, median + afterACorrectionMedianSlackMeters),
            directionShares: scan.directions.compactMap { direction in
                direction.share.map {
                    DirectionShare(facingDegrees: direction.facingDegrees, minimumShare: Double(FrameCorrectionConstants.requiredShare(whereTheScanHad: $0)))
                }
            },
            needsTheFloor: true,
            floorOfTheScanMeters: floorOfTheScan(scan),
            floorOfTheScanHasALevelUnderIt: floorOfTheScanHasALevelUnderIt(scan)
        )
    }

    /// After a correction the median may be this much above the scan's own.
    public static let afterACorrectionMedianSlackMeters = 0.02

    /// The rule for a position check. Its question is "is the frame still the one of the
    /// scan", so it compares with what the scan's own check found: 0.8 times its share, its
    /// median plus 5 cm. A room with many things that are not in the room model has a low
    /// share in its scan, and has the same low share in every position check. A frame that is
    /// off has next to none.
    ///
    /// It never asks more than the fixed rule: the share is the smaller of one half and 0.8
    /// times the share of the scan, the median limit the larger of the fixed limit and the
    /// median of the scan plus 5 cm. A position check looks from one place, the scan walked
    /// the room, so a clean room must not be held to the numbers of its own scan.
    ///
    /// It never asks for less than a quarter. And every wall direction is compared with what
    /// the scan found for that direction, where the scan has it: one wall of bookcases must
    /// not fail a good frame, and a clean wall must not be excused by a cluttered one.
    ///
    /// The fixed rule applies when the scan has no numbers to compare with: no result, too
    /// few wall samples, nothing on its walls, or samples that were not measured by depth.
    public static func forThePositionCheck(after scan: ScanAlignmentResult?) -> ScanAlignmentRule {
        guard let scan, scan.depthSampleCount > 0, scan.ruleVersion >= ScanAlignmentConstants.ruleVersion,
              scan.sampleCount >= ScanAlignmentConstants.minimumSampleCount,
              scan.agreeingCount >= ScanAlignmentConstants.minimumAgreeingCount,
              let median = scan.medianDistanceMeters, median.isFinite else {
            var fixed = fixedForAPositionCheck
            fixed.floorOfTheScanMeters = floorOfTheScan(scan)
            fixed.floorOfTheScanHasALevelUnderIt = floorOfTheScanHasALevelUnderIt(scan)
            return fixed
        }
        let share = Double(scan.agreeingCount) / Double(scan.sampleCount)
        return ScanAlignmentRule(
            toleranceMeters: ScanAlignmentConstants.toleranceMeters,
            minimumShare: positionCheckShare(whereTheScanHad: share),
            largestMedianMeters: max(ofToday.largestMedianMeters, median + ScanAlignmentConstants.positionCheckMedianSlackMeters),
            directionShares: scan.directions.compactMap { direction in
                direction.share.map {
                    DirectionShare(facingDegrees: direction.facingDegrees, minimumShare: positionCheckShare(whereTheScanHad: $0))
                }
            },
            needsTheFloor: true,
            floorOfTheScanMeters: floorOfTheScan(scan),
            floorOfTheScanHasALevelUnderIt: floorOfTheScanHasALevelUnderIt(scan)
        )
    }
}

public enum ScanAlignmentVerdict: String, Codable, Sendable {
    /// Positions found by the camera line up with the room model.
    case aligned
    /// Too few positions line up. Annotations placed now could be in the wrong place.
    case suspect
    /// Not enough samples on walls, or no walls in the model. Nothing can be said.
    case insufficientData
}

/// Why the check did not end with "aligned".
public enum ScanAlignmentReason: String, Codable, Sendable, CaseIterable {
    /// Too few samples on walls lie on walls of the room model: the model is turned or shifted sideways.
    case wallsDoNotMatch
    /// The floor is not at the height of the floor of the room model: the model is shifted up or down.
    case floorHeightDoesNotMatch
    /// Of a position check only: the floor is not at the height at which the check of the
    /// scan found it. The iPad's sense of height has moved since the scan.
    case floorHeightChanged
    case tooFewWallSamples
    /// Walls of one direction only were seen. A shift along them cannot be seen on them.
    case tooFewWallDirections
    case tooFewFloorSamples
    /// The camera frames had no depth, so nothing could be measured.
    case noDepthData
    /// The room model has no floor and no wall to take the floor height from.
    case noFloorInModel
}

/// One position on a surface of the real room, with the normal of that surface.
public struct ScanAlignmentSample: Equatable, Sendable {
    public var position: SIMD3<Float>
    /// Points to the side of the surface that the camera saw.
    public var normal: SIMD3<Float>?
    /// The check uses samples from the depth of a camera frame only (`DepthSampling`).
    public var source: ScanSampleSource
    /// Where the camera was when it saw the position, nil when that is not known.
    public var viewpoint: SIMD3<Float>?
    /// How many samples that were taken this one stands for. 1 unless samples of its kind were
    /// thinned out (`ScanAlignmentSampleCollector`). Shares are counted by weight, so that
    /// thinning never changes them.
    public var weight: Float

    public init(
        position: SIMD3<Float>,
        normal: SIMD3<Float>?,
        source: ScanSampleSource = .depth,
        viewpoint: SIMD3<Float>? = nil,
        weight: Float = 1
    ) {
        self.position = position
        self.normal = normal
        self.source = source
        self.viewpoint = viewpoint
        self.weight = weight.isFinite && weight > 0 ? weight : 1
    }

    /// Nil when the sample has no usable normal or position.
    public var isOnVerticalSurface: Bool? {
        guard let normal, position.x.isFinite, position.y.isFinite, position.z.isFinite else { return nil }
        let length = simd_length(normal)
        guard length.isFinite, length > 0 else { return nil }
        // World Y is up, so the Y part of the unit normal is the sine of its angle to the horizontal.
        let limit = sin(ScanAlignmentConstants.verticalNormalLimitDegrees * .pi / 180)
        return abs(normal.y / length) <= limit
    }

    /// True for floors, table tops, and seats: the normal points up. False for ceilings.
    /// Nil when the sample has no usable normal or position.
    public var isOnUpFacingSurface: Bool? {
        guard let normal, position.x.isFinite, position.y.isFinite, position.z.isFinite else { return nil }
        let length = simd_length(normal)
        guard length.isFinite, length > 0 else { return nil }
        let limit = cos(ScanAlignmentConstants.upFacingNormalLimitDegrees * .pi / 180)
        return normal.y / length >= limit
    }
}

/// What the check found for the walls that face one way. Walls that face each other are two
/// directions: what lies in front of one says nothing about the other.
public struct ScanAlignmentDirection: Codable, Equatable, Sendable {
    /// The way the walls face on the floor plan, into the room, from 0 up to 360 degrees.
    public var facingDegrees: Double
    /// Wall samples of this direction that were compared, counted as what was seen.
    public var sampleCount: Int
    /// How many of them lie on their walls.
    public var agreeingCount: Int
    /// True when the direction has less than its share on its walls and is excused for it:
    /// the walls that face the other way agree, and so does everything else, so what is in
    /// the way are things in front of these walls, not a frame that is off
    /// (`ScanAlignmentCheck.excused`).
    public var isCluttered: Bool
    /// Of the samples that do not lie on their walls: how many lie in front of the walls, on
    /// the side of the room, and how many behind them, counted as what was seen. Nothing real
    /// lies behind a wall, except through glass, slats, an open door, or a recess, or where
    /// the room model put the wall in front of the surface. Nil in files written before the
    /// sides were kept.
    public var inFrontCount: Int?
    public var behindCount: Int?
    /// The median distance from their walls of the samples in front and of those behind. Nil
    /// when there are none.
    public var inFrontMedianMeters: Double?
    public var behindMedianMeters: Double?
    /// Samples whose ray met the wall inside a door, a window, or an opening of the room model,
    /// or within `openingMarginMeters` of one. They say nothing about the wall: a door can sit
    /// back in its frame, stand open, or be glass, a window is glass, an opening is empty. They
    /// are not in `sampleCount`. Nil in files written before they were left out.
    public var inOpeningCount: Int?
    /// Task 125: how far the samples on the walls of this direction were turned against them, in
    /// degrees, as the check of a scan read it (`ScanAlignmentCheck.TurnFit`). Nil when too little
    /// was seen to say, in a position check, and in files written before.
    public var turnDegrees: Double?
    /// Task 125: true when the check of a scan excused this direction together with the walls
    /// opposite, both with things in front of them; false when the two had that shape and were
    /// not excused (a turn, no clean wall on the other axis, a second such pair, or another reason
    /// the scan was serious). Nil otherwise, and in files written before: a file is excused that
    /// way again only when it says true.
    public var excusedWithTheWallOpposite: Bool?

    public init(
        facingDegrees: Double,
        sampleCount: Int,
        agreeingCount: Int,
        isCluttered: Bool = false,
        inFrontCount: Int? = nil,
        behindCount: Int? = nil,
        inFrontMedianMeters: Double? = nil,
        behindMedianMeters: Double? = nil,
        inOpeningCount: Int? = nil,
        turnDegrees: Double? = nil,
        excusedWithTheWallOpposite: Bool? = nil
    ) {
        self.turnDegrees = turnDegrees
        self.excusedWithTheWallOpposite = excusedWithTheWallOpposite
        self.facingDegrees = facingDegrees
        self.sampleCount = sampleCount
        self.agreeingCount = agreeingCount
        self.isCluttered = isCluttered
        self.inFrontCount = inFrontCount
        self.behindCount = behindCount
        self.inFrontMedianMeters = inFrontMedianMeters
        self.behindMedianMeters = behindMedianMeters
        self.inOpeningCount = inOpeningCount
    }

    private enum CodingKeys: String, CodingKey {
        case facingDegrees, sampleCount, agreeingCount, isCluttered
        case inFrontCount, behindCount, inFrontMedianMeters, behindMedianMeters, inOpeningCount
        case turnDegrees, excusedWithTheWallOpposite
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        facingDegrees = try container.decode(Double.self, forKey: .facingDegrees)
        sampleCount = try container.decode(Int.self, forKey: .sampleCount)
        agreeingCount = try container.decode(Int.self, forKey: .agreeingCount)
        isCluttered = try container.decodeIfPresent(Bool.self, forKey: .isCluttered) ?? false
        inFrontCount = try container.decodeIfPresent(Int.self, forKey: .inFrontCount)
        behindCount = try container.decodeIfPresent(Int.self, forKey: .behindCount)
        inFrontMedianMeters = try container.decodeIfPresent(Double.self, forKey: .inFrontMedianMeters)
        behindMedianMeters = try container.decodeIfPresent(Double.self, forKey: .behindMedianMeters)
        inOpeningCount = try container.decodeIfPresent(Int.self, forKey: .inOpeningCount)
        turnDegrees = try container.decodeIfPresent(Double.self, forKey: .turnDegrees)
        excusedWithTheWallOpposite = try container.decodeIfPresent(Bool.self, forKey: .excusedWithTheWallOpposite)
    }

    /// Nil when the direction has no samples.
    public var share: Double? {
        sampleCount > 0 ? Double(agreeingCount) / Double(sampleCount) : nil
    }
}

public struct ScanAlignmentResult: Codable, Equatable, Sendable {
    /// Samples on vertical surfaces that were compared.
    public var sampleCount: Int
    /// Compared samples within the tolerance of a vertical surface of the model.
    public var agreeingCount: Int
    /// Samples that were used for neither test: on ceilings, table tops, or sloped surfaces,
    /// or without a usable normal.
    public var ignoredSampleCount: Int
    /// Median distance of the wall samples from the walls of the model. Nil when nothing could be compared.
    public var medianDistanceMeters: Double?
    public var verdict: ScanAlignmentVerdict
    /// Samples on what was taken for the floor: the lowest level that faces up. The capture
    /// screen shows the same number (`ScanCoverage`).
    public var floorSampleCount: Int
    /// How far the floor that the camera found is from the floor of the room model, up or down.
    /// Nil when the floor was not judged.
    public var floorOffsetMeters: Double?
    /// False when the floor was not judged: it was seen too little, or what was seen lies
    /// above the floor of the room model and can be furniture. The verdict of a scan then
    /// comes from the walls. In files that do not say, true when they have an offset.
    public var floorWasJudged: Bool
    /// How high what was taken for the floor lies over the floor of the room model, below it
    /// when negative. Also there when the floor was not judged, so that it can be seen later
    /// what the samples were. Nil without samples or without a floor in the room model.
    public var floorFoundMeters: Double?
    /// Samples that face up and lie under what was taken for the floor: points that the
    /// depth sensor got wrong, or, since task 91, a real level lower than the floor (steps
    /// going down, a sunken area, the reflections in a glossy floor) when the floor was found
    /// at the floor of the room model (`ScanAlignmentCheck.floorLevel`).
    public var underFloorSampleCount: Int
    /// The lowest and the highest of the samples that were taken for the floor, as heights
    /// over the floor of the room model. `floorFoundMeters` is the one in the middle.
    public var floorLowestMeters: Double?
    public var floorHighestMeters: Double?
    /// Samples that face up and lie at the height of the floor of the room model, give or
    /// take the tolerance, whatever was taken for the floor. Many of them next to a floor that
    /// was found elsewhere say that the floor was seen where the room model has it too.
    public var samplesAtModelFloorCount: Int
    /// Wall directions that had samples, but too few to be judged.
    public var wallDirectionsHardlySeenCount: Int
    /// Of a position check: how far the floor lies from where the check of the scan found
    /// it, negative when lower. Nil when the two were not compared.
    public var floorChangeSinceScanMeters: Double?
    /// Build 78. Of a position check: the floor is further from there than the limit, whatever the
    /// reason says, since walls that disagree come first in the reason. Nil in older files.
    public var floorMovedSinceTheScan: Bool?
    /// Task 91 (review finding 6): true when the floor was the level at the floor of the room model, with a level of
    /// at least `minimumFloorSampleCount` samples under it (steps going down, a sunken area, the reflections in a
    /// glossy floor). A position check then takes the level at the floor of the scan whenever it was seen. Nil in
    /// older files and when there is no such level.
    public var floorHasALevelUnderIt: Bool?
    /// Build 78. How far the level taken for the floor lies under the camera, in the middle of its
    /// samples. A frame that moved takes the camera with it, so this says where the person really
    /// is. Nil when that isn't known.
    public var floorLevelBelowCameraMeters: Double?
    /// Build 78. The ways upright surfaces faced, a wall and the wall opposite being two, whether or
    /// not they face a wall of the room model. Nil in older files.
    public var uprightFacingsSeen: Int?
    /// How much what the check found weighs, by the rule that judged it. Nil when it found
    /// nothing, and in files that were written before the kind existed.
    public var findingKind: ScanFindingKind?

    /// True when the scan can be used as it is: nothing was found, or small things only.
    public var passes: Bool {
        verdict == .aligned || findingKind == .small
    }
    /// Nil when the verdict is aligned.
    public var reason: ScanAlignmentReason?
    /// Directions of walls that had enough samples to be judged.
    public var wallDirectionCount: Int
    /// Samples that were measured by the depth sensor in a camera frame. Only these are used.
    public var depthSampleCount: Int
    /// Samples that came from ARKit's own map. They are refused, and counted here so that it
    /// shows when some part of the app hands them in.
    public var anchorSampleCount: Int
    /// Samples that lie on furniture of the room model. They count neither for nor against.
    public var furnitureSampleCount: Int
    /// Samples on upright surfaces that face no wall of the room model: corners, chair backs,
    /// people. They are not wall samples and do not count in the share.
    public var facingNoWallCount: Int
    /// The version of the rule that gave the verdict (`ScanAlignmentConstants.ruleVersion`).
    /// 1 for results of files that do not say.
    public var ruleVersion: Int
    /// What was found for every wall direction that was judged. Empty in older files.
    public var directions: [ScanAlignmentDirection]

    /// The wall directions that have less than their share on their walls and are excused.
    public var clutteredDirections: [ScanAlignmentDirection] {
        directions.filter(\.isCluttered)
    }

    /// For the recording and the self test: "84 depth samples, 0 anchor samples".
    public var sourceDescription: String {
        "\(depthSampleCount) depth samples, \(anchorSampleCount) anchor samples"
    }

    public init(
        sampleCount: Int,
        agreeingCount: Int,
        ignoredSampleCount: Int,
        medianDistanceMeters: Double?,
        verdict: ScanAlignmentVerdict,
        floorSampleCount: Int = 0,
        floorOffsetMeters: Double? = nil,
        floorWasJudged: Bool? = nil,
        floorFoundMeters: Double? = nil,
        underFloorSampleCount: Int = 0,
        floorLowestMeters: Double? = nil,
        floorHighestMeters: Double? = nil,
        samplesAtModelFloorCount: Int = 0,
        wallDirectionsHardlySeenCount: Int = 0,
        floorChangeSinceScanMeters: Double? = nil,
        findingKind: ScanFindingKind? = nil,
        reason: ScanAlignmentReason? = nil,
        wallDirectionCount: Int = 0,
        depthSampleCount: Int = 0,
        anchorSampleCount: Int = 0,
        furnitureSampleCount: Int = 0,
        facingNoWallCount: Int = 0,
        ruleVersion: Int = 1,
        directions: [ScanAlignmentDirection] = []
    ) {
        self.sampleCount = sampleCount
        self.agreeingCount = agreeingCount
        self.ignoredSampleCount = ignoredSampleCount
        self.medianDistanceMeters = medianDistanceMeters
        self.verdict = verdict
        self.floorSampleCount = floorSampleCount
        self.floorOffsetMeters = floorOffsetMeters
        self.floorWasJudged = floorWasJudged ?? (floorOffsetMeters != nil)
        self.floorFoundMeters = floorFoundMeters
        self.underFloorSampleCount = underFloorSampleCount
        self.floorLowestMeters = floorLowestMeters
        self.floorHighestMeters = floorHighestMeters
        self.samplesAtModelFloorCount = samplesAtModelFloorCount
        self.wallDirectionsHardlySeenCount = wallDirectionsHardlySeenCount
        self.floorChangeSinceScanMeters = floorChangeSinceScanMeters
        self.findingKind = findingKind
        self.reason = reason
        self.wallDirectionCount = wallDirectionCount
        self.depthSampleCount = depthSampleCount
        self.anchorSampleCount = anchorSampleCount
        self.furnitureSampleCount = furnitureSampleCount
        self.facingNoWallCount = facingNoWallCount
        self.ruleVersion = ruleVersion
        self.directions = directions
    }

    private enum CodingKeys: String, CodingKey {
        case sampleCount, agreeingCount, ignoredSampleCount, medianDistanceMeters, verdict
        case floorSampleCount, floorOffsetMeters, reason, wallDirectionCount
        case floorWasJudged, floorFoundMeters, underFloorSampleCount
        case floorLowestMeters, floorHighestMeters, samplesAtModelFloorCount
        case floorMovedSinceTheScan, floorLevelBelowCameraMeters, uprightFacingsSeen, floorHasALevelUnderIt
        case wallDirectionsHardlySeenCount, findingKind, floorChangeSinceScanMeters
        case depthSampleCount, anchorSampleCount, furnitureSampleCount, facingNoWallCount, ruleVersion
        case directions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sampleCount = try container.decode(Int.self, forKey: .sampleCount)
        agreeingCount = try container.decode(Int.self, forKey: .agreeingCount)
        // Files written by earlier versions of the check do not have the fields below.
        ignoredSampleCount = try container.decodeIfPresent(Int.self, forKey: .ignoredSampleCount) ?? 0
        medianDistanceMeters = try container.decodeIfPresent(Double.self, forKey: .medianDistanceMeters)
        verdict = try container.decode(ScanAlignmentVerdict.self, forKey: .verdict)
        floorSampleCount = try container.decodeIfPresent(Int.self, forKey: .floorSampleCount) ?? 0
        floorOffsetMeters = try container.decodeIfPresent(Double.self, forKey: .floorOffsetMeters)
        floorWasJudged = try container.decodeIfPresent(Bool.self, forKey: .floorWasJudged) ?? (floorOffsetMeters != nil)
        floorFoundMeters = try container.decodeIfPresent(Double.self, forKey: .floorFoundMeters)
        underFloorSampleCount = try container.decodeIfPresent(Int.self, forKey: .underFloorSampleCount) ?? 0
        floorLowestMeters = try container.decodeIfPresent(Double.self, forKey: .floorLowestMeters)
        floorHighestMeters = try container.decodeIfPresent(Double.self, forKey: .floorHighestMeters)
        samplesAtModelFloorCount = try container.decodeIfPresent(Int.self, forKey: .samplesAtModelFloorCount) ?? 0
        wallDirectionsHardlySeenCount = try container.decodeIfPresent(Int.self, forKey: .wallDirectionsHardlySeenCount) ?? 0
        findingKind = try container.decodeIfPresent(ScanFindingKind.self, forKey: .findingKind)
        floorChangeSinceScanMeters = try container.decodeIfPresent(Double.self, forKey: .floorChangeSinceScanMeters)
        floorMovedSinceTheScan = try container.decodeIfPresent(Bool.self, forKey: .floorMovedSinceTheScan)
        floorLevelBelowCameraMeters = try container.decodeIfPresent(Double.self, forKey: .floorLevelBelowCameraMeters)
        uprightFacingsSeen = try container.decodeIfPresent(Int.self, forKey: .uprightFacingsSeen)
        floorHasALevelUnderIt = try container.decodeIfPresent(Bool.self, forKey: .floorHasALevelUnderIt)
        reason = try container.decodeIfPresent(ScanAlignmentReason.self, forKey: .reason)
        wallDirectionCount = try container.decodeIfPresent(Int.self, forKey: .wallDirectionCount) ?? 0
        depthSampleCount = try container.decodeIfPresent(Int.self, forKey: .depthSampleCount) ?? 0
        anchorSampleCount = try container.decodeIfPresent(Int.self, forKey: .anchorSampleCount) ?? 0
        furnitureSampleCount = try container.decodeIfPresent(Int.self, forKey: .furnitureSampleCount) ?? 0
        facingNoWallCount = try container.decodeIfPresent(Int.self, forKey: .facingNoWallCount) ?? 0
        ruleVersion = try container.decodeIfPresent(Int.self, forKey: .ruleVersion) ?? 1
        directions = try container.decodeIfPresent([ScanAlignmentDirection].self, forKey: .directions) ?? []
    }
}

/// Why a scan has no result of the alignment check.
public enum ScanAlignmentNotCheckedReason: String, Codable, Sendable, CaseIterable {
    /// The coordinate frame of the scan was not in place after the scan, so no position could be determined.
    case frameNotHeld
    /// The capture was simulated (no LiDAR), so there is nothing to compare.
    case simulatedCapture
}

/// Root of scan-alignment.json
public struct ScanAlignmentDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var roomID: UUID
    public var checkedAt: Date
    public var result: ScanAlignmentResult
    /// True when the verdict was `suspect` and the user chose "Continue Anyway". Annotations of
    /// such a room may not line up with the room model, and readers of an export must be able to see that.
    public var userOverride: Bool
    /// True when the check could not say anything and the user chose "Continue".
    public var acknowledgedUnchecked: Bool
    /// Set when the check did not run at all. The check is then due as soon as it can run.
    public var notChecked: ScanAlignmentNotCheckedReason?
    /// Task 118 (the alignment audit's M4): the scan's own frame against its room model, measured at the end of the scan
    /// (`ScanFrameOffset.measure`), when that measurement was strong. Every later check and correction of the room lines
    /// up with the model moved into the scan's frame. Missing when the two agree, the measurement was weak, and in files
    /// written before.
    public var scanFrameOffset: ScanFrameOffset?
    /// Task 118 review M2: how the end of the scan's measurement of its own frame came out (`ScanFrameMeasured`). Missing in
    /// files written before it.
    public var scanFrameMeasured: ScanFrameMeasured?

    public init(
        schemaVersion: Int = SchemaVersion.current,
        roomID: UUID,
        checkedAt: Date,
        result: ScanAlignmentResult,
        userOverride: Bool = false,
        acknowledgedUnchecked: Bool = false,
        notChecked: ScanAlignmentNotCheckedReason? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.checkedAt = checkedAt
        self.result = result
        self.userOverride = userOverride
        self.acknowledgedUnchecked = acknowledgedUnchecked
        self.notChecked = notChecked
    }

    /// The document of a scan whose check could not run.
    public static func notChecked(roomID: UUID, at date: Date, reason: ScanAlignmentNotCheckedReason) -> ScanAlignmentDocument {
        let result = ScanAlignmentResult(sampleCount: 0, agreeingCount: 0, ignoredSampleCount: 0, medianDistanceMeters: nil, verdict: .insufficientData)
        return ScanAlignmentDocument(roomID: roomID, checkedAt: date, result: result, notChecked: reason)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, roomID, checkedAt, result, userOverride, acknowledgedUnchecked, notChecked, scanFrameOffset, scanFrameMeasured
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        roomID = try container.decode(UUID.self, forKey: .roomID)
        checkedAt = try container.decode(Date.self, forKey: .checkedAt)
        result = try container.decode(ScanAlignmentResult.self, forKey: .result)
        userOverride = try container.decodeIfPresent(Bool.self, forKey: .userOverride) ?? false
        acknowledgedUnchecked = try container.decodeIfPresent(Bool.self, forKey: .acknowledgedUnchecked) ?? false
        notChecked = try container.decodeIfPresent(ScanAlignmentNotCheckedReason.self, forKey: .notChecked)
        scanFrameOffset = try container.decodeIfPresent(ScanFrameOffset.self, forKey: .scanFrameOffset)
        scanFrameMeasured = try container.decodeIfPresent(ScanFrameMeasured.self, forKey: .scanFrameMeasured)
    }

    /// Placing needs a scan that lines up or has small findings only, or the recorded choice
    /// of the user that fits the verdict. For a small finding nothing is asked.
    public var allowsPlacement: Bool {
        if ScanFindings.passesToday(result, notChecked: notChecked) {
            return true
        }
        switch result.verdict {
        case .aligned:
            return true
        case .suspect:
            return userOverride
        case .insufficientData:
            return acknowledgedUnchecked
        }
    }

    /// True when the check never ran for a reason that can go away, so it should run when it can.
    public var needsCheck: Bool {
        notChecked == .frameNotHeld
    }
}

/// What a sample shows, for keeping the samples of a capture in balance.
public enum ScanSampleBucket: Hashable, Sendable {
    /// A surface that faces up.
    case floor
    /// A vertical surface, by the way it faces on the floor plan, with its sign: a wall and
    /// the wall opposite are different buckets.
    case wall(step: Int)
    /// A ceiling, a sloped surface, or a sample without a usable normal.
    case other

    public static func of(_ sample: ScanAlignmentSample) -> ScanSampleBucket {
        if sample.isOnUpFacingSurface == true {
            return .floor
        }
        guard sample.isOnVerticalSurface == true, let normal = sample.normal else { return .other }
        let degrees = atan2(normal.z, normal.x) * 180 / .pi
        let steps = Int((360 / ScanAlignmentConstants.bucketStepDegrees).rounded())
        let step = Int((degrees / ScanAlignmentConstants.bucketStepDegrees).rounded())
        return .wall(step: ((step % steps) + steps) % steps)
    }
}

/// Keeps the samples taken during one capture. Only positions and normals are kept, never frames.
///
/// A long capture is covered from its start to its end, and the kept samples have the shares
/// of what was seen. When there are more than the maximum, all kinds of surfaces are thinned
/// alike: each keeps its share of all samples that ever came in. Only a kind that was seen
/// little keeps more than its share, up to a small minimum, so that a brief look at the floor
/// or at a second side of the room is not lost. Inside a kind, the kept samples are spread
/// evenly over the time of the capture.
///
/// Why the shares matter: the check asks what share of the wall samples lies on walls.
/// Thinning that evens out the kinds (as a version of this collector did) fills the set with
/// corners and chair backs, and a good scan is called suspect.
public struct ScanAlignmentSampleCollector: Sendable {
    private struct Kept: Sendable {
        var sample: ScanAlignmentSample
        /// The how-manieth sample of its bucket it was, counted over the whole capture.
        var number: Int
        /// Its lot in the thinning. Fixed by its number.
        var lot: UInt64
    }

    /// The largest lot that is still taken into a bucket. It goes down with every thinning,
    /// so a new sample has the same chance to be kept as every sample before it had.
    private var limits: [ScanSampleBucket: UInt64] = [:]

    private var buckets: [ScanSampleBucket: [Kept]] = [:]
    /// How many samples of each bucket came in over the whole capture.
    private var received: [ScanSampleBucket: Int] = [:]
    /// The order in which the buckets first appeared, so that `samples` is the same every time.
    private var order: [ScanSampleBucket] = []
    private var lastAdded: TimeInterval?

    public init() {}

    /// Every kept sample with the number of samples it stands for.
    public var samples: [ScanAlignmentSample] {
        order.flatMap { bucket -> [ScanAlignmentSample] in
            let kept = buckets[bucket] ?? []
            guard !kept.isEmpty else { return [] }
            let weight = Float(received[bucket] ?? kept.count) / Float(kept.count)
            return kept.map {
                var sample = $0.sample
                sample.weight = weight
                return sample
            }
        }
    }

    /// True when it is time to take the next samples.
    public func isDue(at time: TimeInterval) -> Bool {
        guard let lastAdded else { return true }
        let interval = min(ScanAlignmentConstants.secondsBetweenSamplesDuringCapture, ScanAlignmentConstants.longestSecondsBetweenSamples)
        return time - lastAdded >= interval
    }

    public mutating func add(_ newSamples: [ScanAlignmentSample], at time: TimeInterval) {
        lastAdded = time
        for sample in newSamples {
            let bucket = ScanSampleBucket.of(sample)
            if buckets[bucket] == nil {
                order.append(bucket)
            }
            let number = received[bucket, default: 0]
            received[bucket] = number + 1
            let lot = Self.lot(of: number)
            // After a thinning only lots under the limit of the bucket are taken.
            if lot <= limits[bucket, default: .max] {
                buckets[bucket, default: []].append(Kept(sample: sample, number: number, lot: lot))
            }
        }
        let held = buckets.values.reduce(0) { $0 + $1.count }
        guard held > ScanAlignmentConstants.maximumSamplesDuringCapture + ScanAlignmentConstants.thinningSlack else { return }
        let all = received.values.reduce(0, +)
        for bucket in order {
            guard let kept = buckets[bucket], let came = received[bucket], all > 0 else { continue }
            let share = Double(ScanAlignmentConstants.maximumSamplesDuringCapture) * Double(came) / Double(all)
            let target = min(kept.count, max(Int(share.rounded()), Self.minimum(of: bucket)))
            if target < kept.count, target > 0 {
                let lots = kept.map(\.lot).sorted()
                let limit = lots[target - 1]
                limits[bucket] = limit
                buckets[bucket] = kept.filter { $0.lot <= limit }
            } else if target == 0 {
                limits[bucket] = 0
                buckets[bucket] = []
            }
        }
    }

    private static func minimum(of bucket: ScanSampleBucket) -> Int {
        switch bucket {
        case .floor: return ScanAlignmentConstants.keptMinimumFloorSamples
        case .wall: return ScanAlignmentConstants.keptMinimumPerWallDirection
        case .other: return 0
        }
    }

    // The samples that stay are chosen by lot. The lot of a sample is fixed by its number, so
    // the same samples stay from one thinning to the next, and the kept ones are spread over
    // the whole capture. Not every n-th sample: the samples of a frame come in the same order
    // every time (the wall first, then what stands in front of it), and picking in step with
    // that order keeps the one and drops the other.

    /// A number that looks random and is the same every time (SplitMix64).
    private static func lot(of number: Int) -> UInt64 {
        var value = UInt64(truncatingIfNeeded: number) &+ 0x9E3779B97F4A7C15
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }
}

/// What the samples of a capture cover so far. Known during the capture, without the room
/// model: it says whether the alignment check will have enough to work with.
public struct ScanCoverage: Equatable, Sendable {
    /// Samples on vertical surfaces.
    public var wallSampleCount: Int
    /// Directions of vertical surfaces with enough samples. Opposite walls are one direction.
    public var wallDirectionCount: Int
    /// Samples on the lowest surface that faces up.
    public var floorSampleCount: Int

    public init(wallSampleCount: Int, wallDirectionCount: Int, floorSampleCount: Int) {
        self.wallSampleCount = wallSampleCount
        self.wallDirectionCount = wallDirectionCount
        self.floorSampleCount = floorSampleCount
    }

    public var hasEnoughWalls: Bool {
        wallSampleCount >= ScanAlignmentConstants.minimumSampleCount
    }

    public var hasEnoughDirections: Bool {
        wallDirectionCount >= ScanAlignmentConstants.minimumWallDirections
    }

    public var hasEnoughFloor: Bool {
        floorSampleCount >= ScanAlignmentConstants.minimumFloorSampleCount
    }

    public var isEnoughForTheCheck: Bool {
        hasEnoughWalls && hasEnoughDirections && hasEnoughFloor
    }

    public static func of(_ all: [ScanAlignmentSample]) -> ScanCoverage {
        let samples = all.filter { $0.source == .depth }
        let vertical = samples.filter { $0.isOnVerticalSurface == true }
        let sameDirection = ScanAlignmentConstants.parallelNormalLimitDegrees / 2 * .pi / 180
        var directions: [(angle: Float, count: Int)] = []
        for sample in vertical {
            guard let normal = sample.normal, let angle = ScanAlignmentCheck.planAngle(of: normal) else { continue }
            if let index = directions.firstIndex(where: { ScanAlignmentCheck.difference($0.angle, angle) <= sameDirection }) {
                directions[index].count += 1
            } else {
                directions.append((angle, 1))
            }
        }
        let upFacing = samples.filter { $0.isOnUpFacingSurface == true }
        let seen = directions.filter { $0.count >= ScanAlignmentConstants.minimumSamplesPerDirection }
        // Directions that are nearly parallel hold the position like one direction.
        let least = ScanAlignmentConstants.minimumAngleBetweenDirectionsDegrees * .pi / 180
        let areApart = seen.contains { first in seen.contains { ScanAlignmentCheck.difference(first.angle, $0.angle) >= least } }
        return ScanCoverage(
            wallSampleCount: vertical.count,
            wallDirectionCount: areApart ? seen.count : min(seen.count, 1),
            floorSampleCount: ScanAlignmentCheck.floorLevel(of: upFacing).sampleCount
        )
    }
}

/// Checks that positions determined by raycasting are in the same coordinate frame as the room
/// model. Used after every scan, and again whenever the frame has to be confirmed physically.
///
/// Why: on the device, RoomPlan sometimes reported a room that was turned by 73 to 79 degrees
/// about the vertical axis against the ARKit world frame (seen in short scans). And in the
/// field, after a session was paused and run again, ARKit's frame was 0.46 m lower and 1.16 m
/// to the side of the frame of the scan. Annotations are placed by raycast in the ARKit frame,
/// so in both cases they would not match the room model.
///
/// Two tests, because each is blind to what the other sees:
///
/// - Walls: samples on vertical surfaces are compared with the vertical surfaces of the model,
///   all together and then for every direction of walls by itself. This sees a turn and a
///   shift to the side. It does not see a shift up or down, which keeps the points of a wall
///   on the plane of that wall.
/// - Floor: the height of the lowest samples that face up is compared with the height of the
///   floor of the model. This sees a shift up or down. It does not see a turn about the
///   vertical axis or a shift to the side.
///
/// Floor and ceiling points are not used for the wall test: a turn about the vertical axis
/// hardly moves them near the origin, so they would agree with a turned model and hide the error.
public enum ScanAlignmentCheck {
    static let verticalKinds: Set<SurfaceKind> = [.wall, .door, .window, .opening]

    private struct WallTest {
        var directions: [ScanAlignmentDirection] = []
        /// Samples that were compared, counted as samples, not by weight.
        var keptCompared = 0
        var compared: Int
        var agreeing: Int
        var onFurniture: Int
        var facingNoWall: Int
        var median: Double?
        var judgedDirections: Int
        /// Directions that had samples, but too few to be judged.
        var hardlySeenDirections = 0
        /// The ways upright surfaces faced, off the furniture of the room model.
        var uprightFacings = 0
        var verdict: ScanAlignmentVerdict
        var reason: ScanAlignmentReason?
    }

    private struct FloorTest {
        enum Outcome {
            case agrees
            case doesNotAgree
            /// Of a position check: not where the check of the scan found it.
            case changedSinceTheScan
            /// Seen too little, or what was seen can be furniture.
            case notJudged
            case noFloorInModel
        }

        var level: FloorLevel
        var outcome: Outcome
        /// How far from the floor of the room model, nil when the floor was not judged.
        var offset: Double?
        /// How high over the floor of the room model, whether judged or not.
        var found: Double?
        /// The lowest and the highest sample of the level, over the floor of the room model.
        var lowest: Double?
        var highest: Double?
        /// Samples that face up and lie at the height of the floor of the room model.
        var atModelFloor = 0
        /// Of a position check: how far from where the check of the scan found the floor.
        var changeSinceScan: Double?

        var wasJudged: Bool { outcome == .agrees || outcome == .doesNotAgree || outcome == .changedSinceTheScan }
    }

    /// The samples that were compared with the walls of one direction on the floor plan.
    /// Shares go by weight, the least numbers go by samples: one sample that stands for a
    /// hundred is still one look at the room.
    private struct WallDirection {
        /// The way the walls face, from 0 up to 360 degrees. A wall and the wall opposite
        /// are two directions.
        var facingDegrees: Double
        /// On the floor plan, between 0 and pi. The same for a wall and the wall opposite.
        var angle: Float
        var sampleCount = 0
        var agreeingCount = 0
        var weight = 0.0
        var agreeingWeight = 0.0
        /// The samples that do not lie on their walls, by distance: in front of their walls,
        /// on the side of the room, and behind them.
        var inFront: [(distance: Double, weight: Double)] = []
        var behind: [(distance: Double, weight: Double)] = []
        /// Samples left out because their ray met the wall in a door, a window, or an opening.
        var inOpeningWeight = 0.0
        /// Task 125: of the samples that miss their walls, those that lie on or in furniture of
        /// the room model, in front of their walls and behind them. Counted above as well; left
        /// out only when the direction is judged in the check of a fresh scan.
        var onFurnitureFrontWeight = 0.0
        var onFurnitureBehindWeight = 0.0
        /// Task 125: the samples that lie on the walls, for the turn they show, each wall of the
        /// direction by itself (by its index among the walls of the room model).
        var turnFits: [Int: TurnFit] = [:]

        /// The turn of the walls of the direction, every wall's weighted by its samples, with that
        /// weight. Nil when no wall showed one.
        var turn: (radians: Double, weight: Double)? {
            let read = turnFits.values.compactMap { fit in fit.turn.map { (turn: $0, weight: fit.weight) } }
            let weight = read.reduce(0) { $0 + $1.weight }
            guard weight > 0 else { return nil }
            return (read.reduce(0) { $0 + $1.turn * $1.weight } / weight, weight)
        }

        func isJudged(amongWallSamplesOfWeight all: Double) -> Bool {
            sampleCount >= ScanAlignmentConstants.minimumSamplesPerDirection
                && all > 0 && weight / all >= ScanAlignmentConstants.minimumShareOfSamplesPerDirection
        }

        func passes(_ rule: ScanAlignmentRule) -> Bool {
            guard agreeingCount >= ScanAlignmentConstants.minimumAgreeingPerDirection, weight > 0 else { return false }
            return agreeingWeight / weight >= rule.minimumShare(facingDegrees: facingDegrees)
        }
    }

    public static func evaluate(
        samples all: [ScanAlignmentSample],
        geometry: RoomGeometry,
        rule: ScanAlignmentRule = .ofToday
    ) -> ScanAlignmentResult {
        // Only what the depth sensor measured in a camera frame is evidence about the real
        // room. A sample from ARKit's own map agrees with the room model by construction.
        let samples = all.filter { $0.source == .depth }
        let vertical = samples.filter { $0.isOnVerticalSurface == true }
        let upFacing = samples.filter { $0.isOnUpFacingSurface == true }
        let floor = floorTest(upFacing, geometry: geometry, rule: rule)
        // A floor that does not match the room model is serious by itself, with its own
        // reason, and then no wall is excused as cluttered. A position check compares the floor
        // with the floor of the scan instead and never gives `doesNotAgree`: a floor that moved
        // since the scan is `changedSinceTheScan`, which `combined` reports before the walls.
        let floorDisagrees = floor.outcome == .doesNotAgree
        let walls = wallTest(vertical, geometry: geometry, rule: rule, floorDisagrees: floorDisagrees)

        let (verdict, reason) = combined(walls: walls, floor: floor, rule: rule)
        var result = ScanAlignmentResult(
            sampleCount: walls.compared,
            agreeingCount: walls.agreeing,
            // Counted as samples that were handed in, not by weight.
            ignoredSampleCount: max(samples.count - walls.keptCompared - (floor.wasJudged ? floor.level.sampleCount : 0), 0),
            medianDistanceMeters: walls.median,
            verdict: verdict,
            floorSampleCount: floor.level.sampleCount,
            floorOffsetMeters: floor.offset,
            floorWasJudged: floor.wasJudged,
            floorFoundMeters: floor.found,
            underFloorSampleCount: floor.level.underCount,
            floorLowestMeters: floor.lowest,
            floorHighestMeters: floor.highest,
            samplesAtModelFloorCount: floor.atModelFloor,
            wallDirectionsHardlySeenCount: walls.hardlySeenDirections,
            floorChangeSinceScanMeters: floor.changeSinceScan,
            reason: reason,
            wallDirectionCount: walls.judgedDirections,
            depthSampleCount: samples.count,
            anchorSampleCount: all.count - samples.count,
            furnitureSampleCount: walls.onFurniture,
            facingNoWallCount: walls.facingNoWall,
            ruleVersion: ScanAlignmentConstants.ruleVersion,
            directions: walls.directions
        )
        result.floorMovedSinceTheScan = rule.floorOfTheScanMeters == nil ? nil : floor.outcome == .changedSinceTheScan
        result.floorLevelBelowCameraMeters = floorLevelBelowCamera(of: floor.level, among: upFacing)
        result.uprightFacingsSeen = walls.uprightFacings
        // Task 91, review finding 6: said only when the expected level was taken over a level of its own under it.
        result.floorHasALevelUnderIt = floor.level.isAtExpectedLevel
            && floor.level.underCount >= ScanAlignmentConstants.minimumFloorSampleCount ? true : nil
        // The walls were judged by `rule` just now, so that is what counts here, not what
        // the numbers would be worth by the rule for a scan.
        result.findingKind = ScanFindings.kind(of: ScanFindings.today(of: result, wallsPass: walls.verdict == .aligned))
        // Build 79: a check that needs the floor and didn't see enough of it can't pass, however
        // well the walls agree. Walls stand upright, so a room shifted in height leaves every wall
        // sample on its wall; only the floor shows it. The floor not judged stays a small finding
        // in the check of a scan, which doesn't need the floor.
        if rule.needsTheFloor, reason == .tooFewFloorSamples {
            result.findingKind = .serious
        }
        return result
    }

    // MARK: - The wall directions

    /// What is known of a wall direction for judging it against the direction opposite.
    private struct DirectionShare {
        var facingDegrees: Double
        /// Nil when the direction has no samples.
        var share: Double?
        /// True when the direction has its share on its walls.
        var passes: Bool
        /// True when it has the share of the fixed rule on its walls, whatever was asked of it.
        var isClean: Bool
    }

    /// For every direction of a file that does not keep the sides of its samples, whether it
    /// is excused as cluttered. The rule of tasks 38 and 39, unchanged, so that such a file
    /// reads as it did. A check of today uses `excused(_:floorDisagrees:)` (a position check)
    /// or `excusedInTheCheckOfAScan` (a scan, task 91).
    ///
    /// A frame that is shifted along one axis moves BOTH walls across that axis off the room
    /// model. A frame that is turned moves all of them. So a direction that fails counts
    /// against the frame only when the direction opposite to it fails too, or was not judged.
    /// When the direction opposite passes, what is in the way are things in front of the wall.
    ///
    /// Two more conditions. The direction must still have a quarter of its own samples on its
    /// walls: after a shift along the axis, the samples of one of the two walls move into the
    /// room and nothing of that wall lies on it, while things in front of the wall opposite
    /// can land on that wall and make it pass. And the direction opposite must be clean by the
    /// fixed rule, not only by a share that was lowered for it because its scan was
    /// cluttered: a clean wall is not excused by a cluttered one.
    private static func cluttered(_ directions: [DirectionShare]) -> [Bool] {
        let opposite = Double(ScanAlignmentConstants.parallelNormalLimitDegrees)
        return directions.map { direction in
            guard !direction.passes, let share = direction.share,
                  share >= ScanAlignmentConstants.minimumShareOfAClutteredDirection else {
                return false
            }
            let across = (direction.facingDegrees + 180).truncatingRemainder(dividingBy: 360)
            return directions.contains {
                $0.passes && $0.isClean && RoomModelPlanes.degreesBetween($0.facingDegrees, across) <= opposite
            }
        }
    }

    private static func shares(of directions: [ScanAlignmentDirection], by rule: ScanAlignmentRule) -> [DirectionShare] {
        directions.map { direction in
            let asked = rule.minimumShare(facingDegrees: direction.facingDegrees)
            let passes = direction.agreeingCount >= ScanAlignmentConstants.minimumAgreeingPerDirection
                && (direction.share ?? 0) >= asked
            let isClean = (direction.share ?? 0) >= ScanAlignmentRule.ofToday.minimumShare
            return DirectionShare(facingDegrees: direction.facingDegrees, share: direction.share, passes: passes, isClean: isClean)
        }
    }

    /// The directions with the ones marked that are excused as cluttered.
    ///
    /// A file that says on which side of the walls the samples lie (task 43 on) is judged
    /// again from its shares by the rule of task 91 (`excusedInTheCheckOfAScan`), which needs
    /// only the shares, so a scan that an earlier build called serious for furniture along two
    /// walls is small today without a new scan. The rule only got more lenient, so what such a
    /// file marked stays marked. By a rule of a position check what the file marks stands. A
    /// file without the sides is judged from its shares as when it was written.
    public static func directionsJudged(
        _ directions: [ScanAlignmentDirection], by rule: ScanAlignmentRule, floorDisagrees: Bool = false
    ) -> [ScanAlignmentDirection] {
        let excused: [Bool]
        if keepsTheSides(directions) {
            guard !rule.needsTheFloor else { return directions }
            let again = excusedInTheCheckOfAScan(directions.map { reading(of: $0, by: rule) }, floorDisagrees: floorDisagrees)
            excused = zip(directions, again).map { $0.isCluttered || $1 }
        } else {
            excused = cluttered(shares(of: directions, by: rule))
        }
        return zip(directions, excused).map { direction, isCluttered in
            var judged = direction
            judged.isCluttered = isCluttered
            return judged
        }
    }

    /// Whether no direction speaks against the frame: each has its share on its walls, or is
    /// excused as cluttered (`directionsJudged`).
    public static func directionsPass(
        _ directions: [ScanAlignmentDirection], by rule: ScanAlignmentRule, floorDisagrees: Bool = false
    ) -> Bool {
        let shares = shares(of: directions, by: rule)
        let excused = directionsJudged(directions, by: rule, floorDisagrees: floorDisagrees).map(\.isCluttered)
        return zip(shares, excused).allSatisfy { $0.passes || $1 }
    }

    private static func keepsTheSides(_ directions: [ScanAlignmentDirection]) -> Bool {
        !directions.isEmpty && directions.allSatisfy(\.sidesAreKnown)
    }

    // MARK: - Where the samples that face up lie

    /// For the recording: how many samples that face up lie at which height over the floor
    /// of the room model, in bands of 10 cm. Bands without samples are left out.
    public static func upFacingHeights(of all: [ScanAlignmentSample], geometry: RoomGeometry) -> [ScanHeightBand] {
        guard let modelFloor = modelFloorHeight(of: geometry) else { return [] }
        var counts: [Int: Int] = [:]
        for sample in all where sample.source == .depth && sample.isOnUpFacingSurface == true {
            let over = Double(sample.position.y - modelFloor)
            guard over.isFinite, abs(over) < plausibleHeightMeters else { continue }
            // A hair is added so that a sample at the edge of a band does not fall under it
            // by the rounding of the numbers.
            counts[Int(((over + bandEdgeHairMeters) / heightBandMeters).rounded(.down)), default: 0] += 1
        }
        return counts.keys.sorted().map { ScanHeightBand(fromMeters: Double($0) / bandsPerMeter, count: counts[$0] ?? 0) }
    }

    static let bandsPerMeter = 10.0
    static let heightBandMeters = 1 / bandsPerMeter
    /// No room is this high: a sample farther from the floor is not a reading of the room.
    static let plausibleHeightMeters = 100.0
    static let bandEdgeHairMeters = 0.0001

    /// The height of the floor of the room model. It comes from floor surfaces only. The lower
    /// edge of the walls is an estimate of RoomPlan, not something it saw.
    static func modelFloorHeight(of geometry: RoomGeometry) -> Float? {
        let corners = geometry.surfaces.filter { $0.kind == .floor }.flatMap(\.worldCorners).map(\.y)
        guard let lowest = corners.min(), lowest.isFinite else { return nil }
        return lowest
    }

    // MARK: - An older result

    /// Whether a stored result would be called aligned by the rule of today. The samples are
    /// not stored, so this goes by the numbers of the result.
    public static func passesTodaysRule(_ result: ScanAlignmentResult) -> Bool {
        verdictToday(of: result) == .aligned && result.verdict == .aligned
    }

    /// What a stored result is worth today. A verdict is never made better by a new rule. An
    /// aligned verdict becomes suspect when its own numbers speak against it, and "could not
    /// be checked" when it was judged by an older rule and nothing speaks against it.
    public static func verdictToday(of result: ScanAlignmentResult) -> ScanAlignmentVerdict {
        guard result.verdict == .aligned else { return result.verdict }
        let enoughWalls = result.sampleCount >= ScanAlignmentConstants.minimumSampleCount
        let wallsAgree = wallsPass(
            comparedCount: result.sampleCount, agreeingCount: result.agreeingCount, medianDistanceMeters: result.medianDistanceMeters
        )
        let floorIsOff = floorCountsToday(result)
            && (result.floorOffsetMeters ?? 0) > ScanAlignmentConstants.floorToleranceMeters
        if (enoughWalls && !wallsAgree) || floorIsOff {
            return .suspect
        }
        // The floor is not asked for: a scan whose floor was not judged goes by its walls.
        let wasJudgedByTodaysRule = result.ruleVersion >= ScanAlignmentConstants.ruleVersion
            && result.depthSampleCount > 0
            && result.wallDirectionCount >= ScanAlignmentConstants.minimumWallDirections
        return wasJudgedByTodaysRule && wallsAgree ? .aligned : .insufficientData
    }

    /// Whether what a stored result says about the floor would count today: the floor was
    /// judged, and from as many samples as are asked for today.
    public static func floorCountsToday(_ result: ScanAlignmentResult) -> Bool {
        result.floorWasJudged && result.floorOffsetMeters != nil
            && result.floorSampleCount >= ScanAlignmentConstants.minimumFloorSampleCount
    }

    /// True for a file written before task 91 whose floor was taken from a level under the
    /// floor of the room model (by more than the tolerance) while at least
    /// `minimumFloorSampleCount` samples lay at the floor of the room model. Steps going down
    /// were taken for the floor. Today the floor is the one at the floor of the room model.
    public static func floorWasTakenFromALevelUnderIt(_ result: ScanAlignmentResult) -> Bool {
        guard floorCountsToday(result), let found = result.floorFoundMeters, found.isFinite else { return false }
        // Review finding 6: and more samples at the floor of the room model than on the level that was taken.
        return found < -ScanAlignmentConstants.floorToleranceMeters
            && result.samplesAtModelFloorCount >= ScanAlignmentConstants.minimumFloorSampleCount
            && result.samplesAtModelFloorCount >= result.floorSampleCount
    }

    /// Whether the floor of a stored result does not agree with the floor of the room model, by
    /// the rule of today.
    public static func floorDisagreesToday(_ result: ScanAlignmentResult) -> Bool {
        floorCountsToday(result)
            && (result.floorOffsetMeters ?? 0) > ScanAlignmentConstants.floorToleranceMeters
            && !floorWasTakenFromALevelUnderIt(result)
    }

    /// The part of the rule that looks at all wall samples together.
    public static func wallsPass(comparedCount: Int, agreeingCount: Int, medianDistanceMeters: Double?) -> Bool {
        guard comparedCount > 0, agreeingCount >= ScanAlignmentConstants.minimumAgreeingCount,
              let median = medianDistanceMeters, median.isFinite,
              median <= ScanAlignmentConstants.largestMedianDistanceMeters else {
            return false
        }
        return wallsPass(comparedWeight: Double(comparedCount), agreeingWeight: Double(agreeingCount), medianDistanceMeters: median)
    }

    /// A test that failed counts more than a test that could not decide.
    private static func combined(
        walls: WallTest, floor: FloorTest, rule: ScanAlignmentRule
    ) -> (ScanAlignmentVerdict, ScanAlignmentReason?) {
        if walls.verdict == .suspect {
            return (.suspect, walls.reason)
        }
        if floor.outcome == .changedSinceTheScan {
            return (.suspect, .floorHeightChanged)
        }
        if floor.outcome == .doesNotAgree {
            return (.suspect, .floorHeightDoesNotMatch)
        }
        if walls.verdict == .insufficientData {
            return (.insufficientData, walls.reason)
        }
        if floor.outcome == .noFloorInModel {
            return (.insufficientData, .noFloorInModel)
        }
        if floor.outcome == .notJudged, rule.needsTheFloor {
            return (.insufficientData, .tooFewFloorSamples)
        }
        return (.aligned, nil)
    }

    // MARK: - Walls

    /// Every sample on a vertical surface is compared with the nearest wall of the room model
    /// that faces the way the sample faces. The sign counts: a wall is seen from inside the
    /// room, so a sample that faces the other way does not lie on it, however near it is.
    /// Samples on furniture of the room model count neither for nor against. Samples that face
    /// no wall of the room model (corners, chair backs, people) are not wall samples and do
    /// not count in the share. Only when they are most of what stands upright do they say
    /// something: then the room is seen at an angle to its model.
    private static func wallTest(
        _ vertical: [ScanAlignmentSample], geometry: RoomGeometry, rule: ScanAlignmentRule, floorDisagrees: Bool
    ) -> WallTest {
        let walls = RoomModelPlanes.walls(of: geometry)
        let openings = walls.filter(\.isOpening)
        let furniture = RoomModelPlanes.furnitureSides(of: geometry)
        let tolerance = Float(rule.toleranceMeters)
        // What lies on furniture of the room model is judged by the tolerance of a scan.
        let furnitureTolerance = Float(ScanAlignmentConstants.toleranceMeters)
        let normalLimit = ScanAlignmentConstants.parallelNormalLimitDegrees
        let sameDirection = Double(normalLimit) / 2

        let boxes = furnitureBoxes(of: geometry)
        var compared: [(distance: Double, weight: Double)] = []
        var directions: [WallDirection] = []
        var onFurniture = 0.0
        var facingNoWall = 0.0
        var facingNoWallCount = 0
        var facings: [(degrees: Double, count: Int)] = []
        for sample in vertical where !walls.isEmpty {
            guard let normal = sample.normal else { continue }
            let weight = Double(sample.weight)
            if let side = RoomModelPlanes.nearest(to: sample.position, facing: normal, among: furniture, normalLimitDegrees: normalLimit),
               side.distance <= furnitureTolerance {
                onFurniture += weight
                continue
            }
            let nearestWall = RoomModelPlanes.nearest(to: sample.position, facing: normal, among: walls, normalLimitDegrees: normalLimit)
            let way = RoomModelPlanes.facingDegrees(of: normal)
            if let known = facings.firstIndex(where: { RoomModelPlanes.degreesBetween($0.degrees, way) <= sameDirection }) {
                facings[known].count += 1
            } else {
                facings.append((way, 1))
            }
            guard let wall = nearestWall, wall.distance.isFinite else {
                facingNoWall += weight
                facingNoWallCount += 1
                continue
            }
            // Walls that face each other are judged apart. Counted together, shelves in
            // front of one wall that land on it after a shift make up for the wall opposite,
            // where nothing agrees any more.
            let facing = RoomModelPlanes.facingDegrees(of: wall.facing)
            let index = directions.firstIndex { RoomModelPlanes.degreesBetween($0.facingDegrees, facing) <= sameDirection } ?? directions.count
            if index == directions.count {
                directions.append(WallDirection(facingDegrees: facing, angle: RoomModelPlanes.axisAngle(of: wall.facing)))
            }
            if meetsAnOpening(sample, plane: walls[wall.index], facing: wall.facing, openings: openings) {
                directions[index].inOpeningWeight += weight
                continue
            }
            compared.append((Double(wall.distance), weight))
            directions[index].sampleCount += 1
            directions[index].weight += weight
            let center = walls[wall.index].center
            let away = simd_dot(sample.position - center, wall.facing)
            // Task 125: what misses its wall by more than twice the tolerance and lies on or in
            // a piece of furniture of the room model (pillows, a headboard, what stands on a
            // desk, the inside of a shelf) is left out when a fresh scan's wall is judged.
            let onFurniture = rule.leavesOutWhatLiesOnFurniture && wall.distance > tolerance && abs(away) > 2 * tolerance
                && boxes.contains { $0.holds(sample.position, margin: tolerance) }
            if wall.distance <= tolerance {
                directions[index].agreeingCount += 1
                directions[index].agreeingWeight += weight
                let along = simd_dot(sample.position - center, simd_cross(SIMD3<Float>(0, 1, 0), wall.facing))
                directions[index].turnFits[wall.index, default: TurnFit()].add(along: Double(along), away: Double(away), weight: weight)
            } else if away >= 0 {
                // The side of the plane of the wall, on which the room lies or not. A sample
                // beside the edge of the wall counts to the side of its plane.
                directions[index].inFront.append((Double(wall.distance), weight))
                if onFurniture { directions[index].onFurnitureFrontWeight += weight }
            } else {
                directions[index].behind.append((Double(wall.distance), weight))
                if onFurniture { directions[index].onFurnitureBehindWeight += weight }
            }
        }
        compared.sort { $0.distance < $1.distance }
        let agreeing = compared.filter { $0.distance <= Double(tolerance) }
        let comparedWeight = compared.reduce(0) { $0 + $1.weight }
        let agreeingWeight = agreeing.reduce(0) { $0 + $1.weight }
        let judged = directions.filter { $0.isJudged(amongWallSamplesOfWeight: comparedWeight) }

        var test = WallTest(
            compared: Int(comparedWeight.rounded()),
            agreeing: Int(agreeingWeight.rounded()),
            onFurniture: Int(onFurniture.rounded()),
            facingNoWall: Int(facingNoWall.rounded()),
            median: median(of: compared),
            judgedDirections: directionsOnTheFloorPlan(judged),
            verdict: .aligned,
            reason: nil
        )
        test.keptCompared = compared.count
        // By the same least numbers as a direction of walls, so a few stray normals don't count.
        let uprightSamples = facings.reduce(0) { $0 + $1.count }
        test.uprightFacings = facings.filter {
            $0.count >= ScanAlignmentConstants.minimumSamplesPerDirection
                && Double($0.count) / Double(uprightSamples) >= ScanAlignmentConstants.minimumShareOfSamplesPerDirection
        }.count
        test.hardlySeenDirections = directions.count - judged.count
        // Task 125: a fresh scan's walls are judged without what lies on or in its furniture.
        // Without the rule nothing is left out, and these are the stored numbers.
        let readings = judged.map { direction -> WallReading in
            let front = direction.inFront.reduce(0) { $0 + $1.weight } - direction.onFurnitureFrontWeight
            let behind = direction.behind.reduce(0) { $0 + $1.weight } - direction.onFurnitureBehindWeight
            let weight = direction.weight - direction.onFurnitureFrontWeight - direction.onFurnitureBehindWeight
            let share = weight > 0 ? direction.agreeingWeight / weight : nil
            let passes = direction.agreeingCount >= ScanAlignmentConstants.minimumAgreeingPerDirection
                && (share ?? 0) >= rule.minimumShare(facingDegrees: direction.facingDegrees)
            return WallReading(
                facingDegrees: direction.facingDegrees, share: share, passes: passes,
                isClean: (share ?? 0) >= ScanAlignmentRule.ofToday.minimumShare, weight: weight,
                inFront: direction.inFront.sorted { $0.distance < $1.distance },
                behind: direction.behind.sorted { $0.distance < $1.distance },
                frontWeight: max(front, 0), behindWeight: max(behind, 0),
                turn: direction.turn?.radians, turnWeight: direction.turn?.weight ?? 0
            )
        }
        // The check of a scan goes by the rule of task 91, a position check by the rule of
        // tasks 38 and 43, which compares with what the scan found.
        let judgedByTheScanRule = rule.needsTheFloor ? nil : judgedInTheCheckOfAScan(readings, floorDisagrees: floorDisagrees)
        let excused = judgedByTheScanRule?.excused ?? excused(readings, floorDisagrees: floorDisagrees)
        let directionsAgree = zip(readings, excused).allSatisfy { $0.passes || $1 }
        test.directions = judged.indices.map { index in
            // Task 125: a direction that fails on its stored numbers and passes without what lies
            // on its furniture is marked, so a stored file reads as the check judged it.
            let (direction, reading) = (judged[index], readings[index])
            let isCluttered = excused[index] || (!direction.passes(rule) && reading.passes)
            return ScanAlignmentDirection(
                facingDegrees: direction.facingDegrees,
                sampleCount: Int(direction.weight.rounded()),
                agreeingCount: Int(direction.agreeingWeight.rounded()),
                isCluttered: isCluttered,
                inFrontCount: Int(reading.inFront.reduce(0) { $0 + $1.weight }.rounded()),
                behindCount: Int(reading.behind.reduce(0) { $0 + $1.weight }.rounded()),
                inFrontMedianMeters: median(of: reading.inFront),
                behindMedianMeters: median(of: reading.behind),
                inOpeningCount: Int(direction.inOpeningWeight.rounded()),
                turnDegrees: judgedByTheScanRule == nil ? nil : reading.turn.map { $0 * 180 / .pi },
                excusedWithTheWallOpposite: judgedByTheScanRule?.pairs[index]
            )
        }
        let upright = comparedWeight + facingNoWall
        let mostFaceNoWall = compared.count + facingNoWallCount >= ScanAlignmentConstants.minimumSampleCount
            && upright > 0 && facingNoWall / upright > ScanAlignmentConstants.largestShareFacingNoWall
        let wallsAgree = agreeing.count >= ScanAlignmentConstants.minimumAgreeingCount
            && wallsPass(comparedWeight: comparedWeight, agreeingWeight: agreeingWeight, medianDistanceMeters: test.median, rule: rule)
        if mostFaceNoWall {
            test.verdict = .suspect
            test.reason = .wallsDoNotMatch
        } else if compared.count < ScanAlignmentConstants.minimumSampleCount {
            test.verdict = .insufficientData
            test.reason = .tooFewWallSamples
        } else if !wallsAgree || !directionsAgree {
            test.verdict = .suspect
            test.reason = .wallsDoNotMatch
        } else if !holdThePosition(judged) {
            test.verdict = .insufficientData
            test.reason = .tooFewWallDirections
        }
        return test
    }

    private static func wallsPass(
        comparedWeight: Double,
        agreeingWeight: Double,
        medianDistanceMeters: Double?,
        rule: ScanAlignmentRule = .ofToday
    ) -> Bool {
        guard comparedWeight > 0, let median = medianDistanceMeters, median.isFinite,
              median <= rule.largestMedianMeters else {
            return false
        }
        return agreeingWeight / comparedWeight >= rule.minimumShare
    }

    /// How many directions the judged walls have on the floor plan, where a wall and the wall
    /// opposite are one.
    private static func directionsOnTheFloorPlan(_ judged: [WallDirection]) -> Int {
        let same = ScanAlignmentConstants.parallelNormalLimitDegrees / 2 * .pi / 180
        var angles: [Float] = []
        for direction in judged where !angles.contains(where: { difference($0, direction.angle) <= same }) {
            angles.append(direction.angle)
        }
        return angles.count
    }

    /// At least two directions, and two of them far enough from parallel.
    private static func holdThePosition(_ judged: [WallDirection]) -> Bool {
        guard directionsOnTheFloorPlan(judged) >= ScanAlignmentConstants.minimumWallDirections else { return false }
        let least = ScanAlignmentConstants.minimumAngleBetweenDirectionsDegrees * .pi / 180
        return judged.contains { first in
            judged.contains { difference(first.angle, $0.angle) >= least }
        }
    }

    /// Nil for a normal that points straight up or down, or is not a number.
    static func planAngle(of normal: SIMD3<Float>) -> Float? {
        guard normal.x.isFinite, normal.z.isFinite, abs(normal.x) + abs(normal.z) > 0 else { return nil }
        let angle = atan2(normal.z, normal.x)
        return angle < 0 ? angle + .pi : (angle >= .pi ? angle - .pi : angle)
    }

    static func difference(_ first: Float, _ second: Float) -> Float {
        let apart = abs(first - second)
        return min(apart, .pi - apart)
    }

    // MARK: - Floor

    /// What is taken for the floor: the lowest level that faces up.
    struct FloorLevel: Equatable {
        /// The heights of its samples, sorted.
        var heights: [Float] = []
        /// Samples that face up and lie under it.
        var underCount = 0
        /// True when it has enough samples to be a floor, and little enough lies under it.
        var isSeen = false
        /// Task 91: true when it is the level at the expected height, taken over a lower level.
        var isAtExpectedLevel = false

        var sampleCount: Int { heights.count }

        /// The height in the middle of its samples.
        var height: Float? { heights.isEmpty ? nil : heights[heights.count / 2] }
    }

    /// The one place that says what of the samples is the floor. The capture screen, the
    /// check of a scan, the position check, and the estimate of a correction all ask here, so
    /// they all count the same samples.
    ///
    /// The floor is the lowest level that faces up and has enough samples: a band of
    /// `floorBandMeters` with at least `minimumFloorSampleCount` samples in it. Table tops and
    /// seats above it do not matter, however many there are. What lies under that level is
    /// counted and left out: points that the depth sensor got wrong, or, when the level is
    /// the one at `expected`, a real level lower than the floor.
    ///
    /// `expected` is the height where the floor should be (task 91): the floor of the room
    /// model in the check of a scan, the floor of the scan in a position check of a room whose
    /// scan saw a level under its floor. When the samples within `floorBandMeters` of it, to
    /// either side, are at least `minimumFloorSampleCount`, they are the floor, whatever lies
    /// lower. Steps going down, a sunken area, and the reflections in a glossy floor lie
    /// lower, and they are real: "nothing real lies under the floor" was not true. Found on
    /// the owner's iPad (2026-11-24 17:36): 43 samples on steps 0.42 m down were taken for
    /// the floor while 352 lay at the floor of the room model.
    ///
    /// When no band has enough samples, the fullest band is returned, the lowest of them when
    /// several are as full, with `isSeen` false: its count is what the capture screen shows
    /// while it asks for the floor.
    static func floorLevel(of upFacing: [ScanAlignmentSample], expected: Float? = nil) -> FloorLevel {
        let heights = upFacing.map(\.position.y).filter(\.isFinite).sorted()
        let lowest = lowestLevel(of: heights)
        let band = ScanAlignmentConstants.floorBandMeters
        guard let expected, expected.isFinite, let found = lowest.height, found < expected - band else { return lowest }
        let atExpected = heights.filter { abs($0 - expected) <= band }
        let under = heights.filter { $0 < expected - band }.count
        // Review finding 6: and at least as many as lie under it. A small level at the expected height over a much
        // larger floor (a seat after a frame that dropped, a room model whose floor is too high) is not the floor.
        guard atExpected.count >= ScanAlignmentConstants.minimumFloorSampleCount, atExpected.count >= under else { return lowest }
        return FloorLevel(heights: atExpected, underCount: under, isSeen: true, isAtExpectedLevel: true)
    }

    /// The lowest band of `floorBandMeters` with enough samples. `heights` is sorted.
    private static func lowestLevel(of heights: [Float]) -> FloorLevel {
        guard !heights.isEmpty else { return FloorLevel() }
        var fullest = 0..<0
        var end = 0
        for start in heights.indices {
            while end < heights.count, heights[end] - heights[start] <= ScanAlignmentConstants.floorBandMeters {
                end += 1
            }
            if end - start >= ScanAlignmentConstants.minimumFloorSampleCount {
                let allowedUnder = max(
                    Double(ScanAlignmentConstants.ignoredLowestSamples),
                    ScanAlignmentConstants.largestShareUnderTheFloor * Double(end - start)
                )
                return FloorLevel(heights: Array(heights[start..<end]), underCount: start, isSeen: Double(start) <= allowedUnder)
            }
            if end - start > fullest.count {
                fullest = start..<end
            }
        }
        return FloorLevel(heights: Array(heights[fullest]), underCount: fullest.lowerBound, isSeen: false)
    }

    private static func floorLevelBelowCamera(of level: FloorLevel, among upFacing: [ScanAlignmentSample]) -> Double? {
        guard let low = level.heights.first, let high = level.heights.last else { return nil }
        let below = upFacing.compactMap { sample -> Float? in
            guard let viewpoint = sample.viewpoint, sample.position.y >= low, sample.position.y <= high else { return nil }
            return viewpoint.y - sample.position.y
        }.sorted()
        return below.isEmpty ? nil : Double(below[below.count / 2])
    }

    /// The floor is judged when it was seen. (`floorLevel`)
    ///
    /// A level that lies ABOVE the floor of the room model by more than the tolerance can be
    /// a table or a bed, seen while the floor was not. The check of a scan does not judge the
    /// floor by it. A position check does: there the user is asked to point at the floor, and
    /// a frame that rose must not pass. A level that lies UNDER the floor of the room model
    /// speaks against the frame, unless the floor was seen where it should be as well (task 91):
    /// then the lower level is steps going down, a sunken area, or reflections in a glossy
    /// floor, and it is counted under the floor. Where the floor should be: at the floor of the
    /// room model in the check of a scan. In a position check at the floor of the scan, and only
    /// when the scan itself saw a level under its floor (`floorOfTheScanHasALevelUnderIt`):
    /// otherwise a frame that rose by the height of a seat would find the seat at the floor.
    private static func floorTest(_ upFacing: [ScanAlignmentSample], geometry: RoomGeometry, rule: ScanAlignmentRule) -> FloorTest {
        guard let modelFloor = modelFloorHeight(of: geometry) else {
            return FloorTest(level: floorLevel(of: upFacing), outcome: .noFloorInModel, offset: nil, found: nil)
        }
        let expected: Float?
        if let floorOfTheScan = rule.floorOfTheScanMeters {
            expected = rule.floorOfTheScanHasALevelUnderIt ? modelFloor + Float(floorOfTheScan) : nil
        } else {
            expected = rule.needsTheFloor ? nil : modelFloor
        }
        let level = floorLevel(of: upFacing, expected: expected)
        let tolerance = Float(ScanAlignmentConstants.floorToleranceMeters)
        var test = FloorTest(level: level, outcome: .notJudged, offset: nil, found: nil)
        test.atModelFloor = upFacing.filter { $0.position.y.isFinite && abs($0.position.y - modelFloor) <= tolerance }.count
        guard let height = level.height else { return test }
        let found = Double(height - modelFloor)
        test.found = found
        test.lowest = level.heights.first.map { Double($0 - modelFloor) }
        test.highest = level.heights.last.map { Double($0 - modelFloor) }
        guard level.isSeen else { return test }
        test.offset = abs(found)
        if let floorOfTheScan = rule.floorOfTheScanMeters {
            // A position check: is the floor still where the check of the scan found it? That
            // is where the depth sensor puts the floor of this room, whether or not it is
            // where the room model has it.
            let change = found - floorOfTheScan
            test.changeSinceScan = change
            test.outcome = abs(change) <= rule.floorLimitMeters ? .agrees : .changedSinceTheScan
            return test
        }
        test.offset = nil
        if found > ScanAlignmentConstants.floorToleranceMeters, !rule.needsTheFloor {
            return test
        }
        test.outcome = abs(found) <= ScanAlignmentConstants.floorToleranceMeters ? .agrees : .doesNotAgree
        test.offset = abs(found)
        return test
    }
}
