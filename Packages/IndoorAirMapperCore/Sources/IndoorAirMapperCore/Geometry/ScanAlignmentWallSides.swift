import Foundation
import simd

// Where the samples of a wall direction lie, and which of them say nothing about the wall.
//
// Found in the owner's room "Huddle" (task 43): one wall read 0.17 to 0.28 of its samples on
// its walls in four scans, while the other walls and the floor agreed. That wall is 2.63 m wide
// and holds a door of 1.83 by 2.42 m. The vent finder saw the surface inside the door 0.11 to
// 0.21 m behind the wall of the room model, and the wall above the door on it. The check
// measured the door against the plane of the wall and blamed the wall. Now a sample whose ray
// meets the wall inside a door, a window, or an opening is left out, and every direction keeps
// how many were left out and on which side of the wall the others lie.

public extension ScanAlignmentDirection {
    /// True when the file says on which side of the walls the samples lie.
    var sidesAreKnown: Bool {
        inFrontCount != nil && behindCount != nil
    }

    /// The share of all samples of the direction that lie in front of their walls, beyond the
    /// tolerance. Nil when the sides are not known.
    var shareInFront: Double? {
        guard let inFrontCount, sampleCount > 0 else { return nil }
        return Double(inFrontCount) / Double(sampleCount)
    }

    /// The same, behind the walls.
    var shareBehind: Double? {
        guard let behindCount, sampleCount > 0 else { return nil }
        return Double(behindCount) / Double(sampleCount)
    }

    /// For the recorder: `front=0.09 frontMedian=0.412 behind=0.68 behindMedian=0.131`.
    var sidesLine: String {
        let opening = " inOpening=" + (inOpeningCount.map(String.init) ?? "none")
        guard let front = shareInFront, let behind = shareBehind else { return "front=none behind=none" + opening }
        let locale = Locale(identifier: "en_US_POSIX")
        func meters(_ value: Double?) -> String {
            value.map { String(format: "%.3f", locale: locale, $0) } ?? "none"
        }
        return "front=" + String(format: "%.2f", locale: locale, front) + " frontMedian=\(meters(inFrontMedianMeters))"
            + " behind=" + String(format: "%.2f", locale: locale, behind) + " behindMedian=\(meters(behindMedianMeters))" + opening
    }
}

extension ScanAlignmentCheck {
    /// What one judged wall direction showed in a check, with the distances of its samples
    /// that do not lie on their walls.
    struct WallReading {
        var facingDegrees: Double
        /// By weight. Nil without samples.
        var share: Double?
        /// True when the direction has its share on its walls, by the rule of the check.
        var passes: Bool
        /// True when it has the share of the fixed rule on its walls.
        var isClean: Bool
        var weight: Double
        /// Sorted by distance.
        var inFront: [(distance: Double, weight: Double)]
        var behind: [(distance: Double, weight: Double)]
        /// The weight of the samples in front of their walls and behind them, beyond the
        /// tolerance. From the lists above in a check, from the counts of a stored file.
        var frontWeight: Double
        var behindWeight: Double

        init(
            facingDegrees: Double, share: Double?, passes: Bool, isClean: Bool, weight: Double,
            inFront: [(distance: Double, weight: Double)], behind: [(distance: Double, weight: Double)],
            frontWeight: Double? = nil, behindWeight: Double? = nil
        ) {
            self.facingDegrees = facingDegrees
            self.share = share
            self.passes = passes
            self.isClean = isClean
            self.weight = weight
            self.inFront = inFront
            self.behind = behind
            self.frontWeight = frontWeight ?? inFront.reduce(0) { $0 + $1.weight }
            self.behindWeight = behindWeight ?? behind.reduce(0) { $0 + $1.weight }
        }

        /// Task 125: true when the wall fails the way a wall with things in front of it does: it
        /// keeps a quarter of its samples on it, and of those that miss it at most a quarter lie
        /// behind it. A frame that is shifted along the axis of the wall puts the surface of one
        /// of the two walls of that axis behind it and leaves nothing of the other on it, and a
        /// frame that is turned about a place in the room puts some of every wall behind it.
        var failsLikeAWallWithThingsInFront: Bool {
            guard !passes, let share, share >= ScanAlignmentConstants.minimumShareOfAClutteredDirection else { return false }
            let misses = frontWeight + behindWeight
            return misses <= 0 || behindWeight <= ScanAlignmentConstants.largestShareBehindOfAClutteredWall * misses
        }
    }

    /// True when the ray from the camera to the sample meets the plane of its wall inside a
    /// door, a window, or an opening of the room model that belongs to that wall, or within
    /// the margin around it. Without a known viewpoint the sample is taken straight onto the
    /// plane.
    static func meetsAnOpening(_ sample: ScanAlignmentSample, plane: ModelPlane, facing: SIMD3<Float>, openings: [ModelPlane]) -> Bool {
        guard !openings.isEmpty else { return false }
        let point = sample.position
        var met = point - facing * simd_dot(point - plane.center, facing)
        if let viewpoint = sample.viewpoint {
            let ray = point - viewpoint
            let across = simd_dot(ray, facing)
            if abs(across) > 1e-4 {
                let along = simd_dot(plane.center - viewpoint, facing) / across
                if along > 0, along.isFinite {
                    met = viewpoint + ray * along
                }
            }
        }
        let parallel = cos(ScanAlignmentConstants.parallelNormalLimitDegrees * .pi / 180)
        let margin = ScanAlignmentConstants.openingMarginMeters
        return openings.contains { opening in
            guard abs(simd_dot(opening.normal, facing)) >= parallel,
                  abs(simd_dot(opening.center - plane.center, facing)) <= ScanAlignmentConstants.openingPlaneDistanceMeters else {
                return false
            }
            let offset = met - opening.center
            return abs(simd_dot(offset, opening.along)) <= opening.halfWidth + margin
                && met.y >= opening.lowest - margin && met.y <= opening.highest + margin
        }
    }

    /// For every judged direction of a check, whether it is excused although it has less than
    /// its share on its walls: the rule of task 38 (the wall opposite passes and is clean, and
    /// the direction still has a quarter of its samples on its walls), with two more
    /// conditions since task 43. Nothing is excused when the directions that fail do not all
    /// lie on one axis: walls of two axes that read badly are what a turned room model does.
    /// Nothing is excused either when the floor was judged and does not agree: a frame that is
    /// off can move both. A wall and the wall opposite that both fail are not excused.
    static func excused(_ readings: [WallReading], floorDisagrees: Bool) -> [Bool] {
        let none = Array(repeating: false, count: readings.count)
        let failing = readings.indices.filter { !readings[$0].passes }
        guard let first = failing.first, !floorDisagrees, failing.count <= 2,
              failing.allSatisfy({ $0 == first || areOpposite(readings[$0], readings[first]) }) else {
            return none
        }
        return readings.map { wall in
            guard !wall.passes, let share = wall.share,
                  share >= ScanAlignmentConstants.minimumShareOfAClutteredDirection,
                  let across = opposite(of: wall, among: readings) else {
                return false
            }
            return across.passes && across.isClean
        }
    }

    /// The rule of task 91 for the check of a scan. The position check keeps `excused`, which
    /// compares with the scan.
    ///
    /// In the check of a scan the room model and the samples come from one session. What the
    /// check is for is a room model that is turned (RoomPlan reported rooms turned by 73 to 80
    /// degrees) or shifted. A turn moves every wall off, so no axis keeps a clean wall. A shift
    /// along one axis moves both walls of that axis off, in opposite directions, or leaves
    /// nothing on the one wall that was seen. So the walls that fail are serious only when:
    ///
    /// - both walls of one axis were judged and both fail (the shift),
    /// - a wall that fails has less than a quarter of its samples on it (a shift that left
    ///   nothing on it),
    /// - fewer than two axes at least 45 degrees apart have a clean wall (the turn),
    /// - or the floor was judged and does not agree (a frame that is off can move both).
    ///
    /// Every other wall that fails is excused as cluttered (a small finding). Before task 91
    /// two walls that fail on two axes were never excused, and neither was a wall whose
    /// opposite was not seen: 4 of the 5 scans the iPad called serious in builds 91 to 96 were
    /// furnished rooms with clean walls on two axes.
    ///
    /// Task 125: both walls of one axis that fail are no shift when both fail the way a wall
    /// with things in front of it does (`failsLikeAWallWithThingsInFront`): a shift puts the
    /// surface of one of them behind it, or leaves nothing on it. Such an axis then also holds
    /// for the two axes, next to an axis with a clean wall. The owner's bedroom (2026-11-27,
    /// a bed and two cabinets along one wall, a desk and a sofa along the walls opposite) was
    /// called serious by both rules, with 31 and 48 percent on the two walls and about a tenth
    /// of their misses behind them.
    static func excusedInTheCheckOfAScan(_ readings: [WallReading], floorDisagrees: Bool) -> [Bool] {
        let none = Array(repeating: false, count: readings.count)
        let failing = readings.filter { !$0.passes }
        guard !failing.isEmpty, !floorDisagrees else { return none }
        let leftNothing = failing.contains { ($0.share ?? 0) < ScanAlignmentConstants.minimumShareOfAClutteredDirection }
        let isClutteredPair = { (first: WallReading, second: WallReading) in
            first.failsLikeAWallWithThingsInFront && second.failsLikeAWallWithThingsInFront
        }
        let axisFails = failing.contains { wall in
            failing.contains { areOpposite(wall, $0) && !isClutteredPair(wall, $0) }
        }
        let clean = readings.filter { $0.passes && $0.isClean }
        let clutteredAxes = failing.filter { wall in failing.contains { areOpposite(wall, $0) && isClutteredPair(wall, $0) } }
        let holding = clean.isEmpty ? [] : clean + clutteredAxes
        let least = Double(ScanAlignmentConstants.minimumAngleBetweenDirectionsDegrees)
        let twoAxesHold = holding.contains { first in
            holding.contains { degreesBetweenAxes(first.facingDegrees, $0.facingDegrees) >= least }
        }
        guard !leftNothing, !axisFails, twoAxesHold else { return none }
        return readings.map { !$0.passes }
    }

    /// The angle between the axes of two walls, from 0 to 90 degrees: a wall and the wall
    /// opposite lie on one axis.
    static func degreesBetweenAxes(_ first: Double, _ second: Double) -> Double {
        let apart = RoomModelPlanes.degreesBetween(first, second)
        return min(apart, 180 - apart)
    }

    /// What a stored direction says, for judging it again from its numbers.
    static func reading(of direction: ScanAlignmentDirection, by rule: ScanAlignmentRule) -> WallReading {
        let share = direction.share
        let passes = direction.agreeingCount >= ScanAlignmentConstants.minimumAgreeingPerDirection
            && (share ?? 0) >= rule.minimumShare(facingDegrees: direction.facingDegrees)
        return WallReading(
            facingDegrees: direction.facingDegrees, share: share, passes: passes,
            isClean: (share ?? 0) >= ScanAlignmentRule.ofToday.minimumShare, weight: Double(direction.sampleCount),
            inFront: [], behind: [],
            frontWeight: Double(direction.inFrontCount ?? 0), behindWeight: Double(direction.behindCount ?? 0)
        )
    }

    private static func areOpposite(_ first: WallReading, _ second: WallReading) -> Bool {
        let across = (first.facingDegrees + 180).truncatingRemainder(dividingBy: 360)
        return RoomModelPlanes.degreesBetween(second.facingDegrees, across) <= Double(ScanAlignmentConstants.parallelNormalLimitDegrees)
    }

    private static func opposite(of wall: WallReading, among readings: [WallReading]) -> WallReading? {
        let across = (wall.facingDegrees + 180).truncatingRemainder(dividingBy: 360)
        return readings
            .filter { areOpposite(wall, $0) }
            .min { RoomModelPlanes.degreesBetween($0.facingDegrees, across) < RoomModelPlanes.degreesBetween($1.facingDegrees, across) }
    }

    /// Task 125: the box of a piece of furniture of the room model, upright, for leaving out of
    /// the wall test what lies on or in it.
    struct FurnitureBox {
        var center: SIMD3<Float>
        /// Unit, horizontal, along the box's width and depth.
        var width: SIMD3<Float>
        var depth: SIMD3<Float>
        var half: SIMD3<Float>

        /// True when the point lies in the box grown by `furnitureBoxMarginMeters` to the sides
        /// and below, and by `furnitureHeadroomMeters` above.
        func holds(_ point: SIMD3<Float>) -> Bool {
            let offset = point - center
            let margin = ScanAlignmentConstants.furnitureBoxMarginMeters
            return abs(simd_dot(offset, width)) <= half.x + margin
                && abs(simd_dot(offset, depth)) <= half.z + margin
                && offset.y >= -half.y - margin
                && offset.y <= half.y + ScanAlignmentConstants.furnitureHeadroomMeters
        }
    }

    static func furnitureBoxes(of geometry: RoomGeometry) -> [FurnitureBox] {
        geometry.objects.compactMap { object in
            let matrix = object.transform.simdMatrix
            let center = SIMD3<Float>(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
            let half = SIMD3<Float>(object.dimensions.x, object.dimensions.y, object.dimensions.z) / 2
            guard let width = RoomModelPlanes.horizontal(SIMD3(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z)),
                  let depth = RoomModelPlanes.horizontal(SIMD3(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z)),
                  [center.x, center.y, center.z, half.x, half.y, half.z].allSatisfy(\.isFinite) else {
                return nil
            }
            return FurnitureBox(center: center, width: width, depth: depth, half: half)
        }
    }

    /// The distance below which half of the weight lies. `sorted` is sorted by distance.
    static func median(of sorted: [(distance: Double, weight: Double)]) -> Double? {
        let all = sorted.reduce(0) { $0 + $1.weight }
        guard all > 0 else { return nil }
        var passed = 0.0
        for entry in sorted {
            passed += entry.weight
            if passed > all / 2 {
                return entry.distance
            }
        }
        return sorted.last?.distance
    }
}
