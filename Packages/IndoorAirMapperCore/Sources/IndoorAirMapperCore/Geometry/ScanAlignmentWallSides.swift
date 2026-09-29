import Foundation

// On which side of its walls a wall direction's samples lie, and what that says.
//
// Found in the owner's room "Huddle" (task 43): one wall read 0.17 to 0.28 of its samples on
// its walls in four scans, while the other walls and the floor agreed. The vent finder saw the
// surface of the wide door in that wall 0.11 to 0.21 m behind the wall of the room model, just
// beyond the tolerance of 0.10 m. The excuse of a cluttered wall asked for a quarter of the
// wall's own samples, so the verdict changed with every scan. That quarter stood for "a frame
// that is shifted along the axis leaves nothing of this wall on it". The side of the samples
// tells that case apart directly: a shift puts the surface of one wall behind it and the
// surface of the wall opposite in front of its own, at the same distance.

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
        guard let front = shareInFront, let behind = shareBehind else { return "front=none behind=none" }
        let locale = Locale(identifier: "en_US_POSIX")
        func meters(_ value: Double?) -> String {
            value.map { String(format: "%.3f", locale: locale, $0) } ?? "none"
        }
        return "front=" + String(format: "%.2f", locale: locale, front) + " frontMedian=\(meters(inFrontMedianMeters))"
            + " behind=" + String(format: "%.2f", locale: locale, behind) + " behindMedian=\(meters(behindMedianMeters))"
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

        var shareInFront: Double { share(of: inFront) }
        var shareBehind: Double { share(of: behind) }

        func share(of side: [(distance: Double, weight: Double)]) -> Double {
            weight > 0 ? side.reduce(0) { $0 + $1.weight } / weight : 0
        }

        /// The share of all samples of the direction that lie on `side` within the tolerance
        /// of `distance`.
        func share(of side: [(distance: Double, weight: Double)], near distance: Double?) -> Double {
            guard let distance else { return 0 }
            let near = side.filter { abs($0.distance - distance) <= ScanAlignmentConstants.toleranceMeters }
            return share(of: near)
        }
    }

    /// For every judged direction of a check, whether it is excused although it has less than
    /// its share on its walls.
    ///
    /// Nothing is excused when the directions that fail do not all lie on one axis (a wall and
    /// the wall opposite): walls of two axes that read badly are what a turned room model
    /// does. Nothing is excused either when the floor was judged and does not agree: a frame
    /// that is off can move both.
    ///
    /// A direction that fails while the wall opposite passes and is clean by the fixed rule is
    /// excused when it still has a quarter of its samples on its walls, as before. With less,
    /// it is excused when its samples do not lie as a shift along the axis would put them: then
    /// the surface of the wall opposite lies behind that wall and the samples of this wall in
    /// front of it. Its own samples may lie anywhere else: behind it (glass, slats, an open
    /// door, a recess, a wall of the model placed in front of the surface) or in front of it
    /// (things that stand there).
    ///
    /// When a wall and the wall opposite both fail, both are excused unless the samples of one
    /// lie in front of it and the samples of the other behind it at about the same distance,
    /// which is what a shift does to a room.
    static func excused(_ readings: [WallReading], floorDisagrees: Bool) -> [Bool] {
        let none = Array(repeating: false, count: readings.count)
        let failing = readings.indices.filter { !readings[$0].passes }
        guard let first = failing.first, !floorDisagrees, failing.count <= 2,
              failing.allSatisfy({ $0 == first || areOpposite(readings[$0], readings[first]) }) else {
            return none
        }
        return readings.indices.map { index in
            let wall = readings[index]
            guard !wall.passes, let across = opposite(of: wall, among: readings) else { return false }
            guard across.passes else {
                return !fitsAShift(wall, across)
            }
            guard across.isClean else { return false }
            if let share = wall.share, share >= ScanAlignmentConstants.minimumShareOfAClutteredDirection {
                return true
            }
            return !fitsAShiftPastACleanWall(wall, across)
        }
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

    /// The wall opposite passes, so after a shift it would have things in front of it that
    /// landed on it, and its own surface behind it. And the samples of this wall would lie in
    /// front of it. A wall opposite that passes with its own surface in front of it would need
    /// something behind it at the depth of the shift.
    private static func fitsAShiftPastACleanWall(_ wall: WallReading, _ across: WallReading) -> Bool {
        let least = ScanAlignmentConstants.minimumShareOfAShiftSide
        return across.shareBehind >= least && wall.shareInFront >= least && wall.shareInFront >= wall.shareBehind
    }

    /// Both walls fail. A shift puts the samples of one in front of it and those of the other
    /// behind it, the surfaces of both at the distance of the shift.
    private static func fitsAShift(_ first: WallReading, _ second: WallReading) -> Bool {
        let least = ScanAlignmentConstants.minimumShareOfAShiftSide
        return [(first, second), (second, first)].contains { front, behind in
            guard front.shareInFront >= least, behind.shareBehind >= least else { return false }
            return front.share(of: front.inFront, near: median(of: behind.behind)) >= least
                || behind.share(of: behind.behind, near: median(of: front.inFront)) >= least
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
