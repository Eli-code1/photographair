import simd

/// Rounds the drift part of a pathway. Air does not turn on a point: the drift is drawn as a smooth curve instead
/// of straight pieces with sharp bends at its way points and corners. The rounded line is checked again against
/// walls, closed bodies, and table tops; where rounding would cut through one, that stretch keeps its bend.
enum AirflowDriftRounding {
    /// `line` with its drift part rounded. The air stream part and both ends of the drift stay where they are.
    static func rounded(_ line: AirflowStreamline, in space: AirflowSpace) -> AirflowStreamline {
        guard let start = line.driftStartIndex, line.points.count - start > 3 else { return line }
        let original = line.points[start...].map(\.simd)
        var smooth = original
        // Each pass moves every inner point halfway toward the middle of its neighbors. At 0.1 m point spacing the
        // passes together round a corner over about 0.3 to 0.4 m on each side.
        for _ in 0..<AirflowConstants.driftRoundingPasses {
            var next = smooth
            for index in 1..<(smooth.count - 1) {
                let middle = (smooth[index - 1] + smooth[index + 1]) / 2
                next[index] = smooth[index] + (middle - smooth[index]) / 2
            }
            smooth = next
        }
        // Where the rounded curve would run into a wall or furniture, the original points come back around there,
        // step by step, until it runs clear. At worst the whole drift keeps its original points.
        var window = AirflowConstants.driftRoundingPasses / 2
        for _ in 0..<AirflowConstants.driftRoundingPasses {
            guard let bad = firstBlockedSegment(smooth, in: space) else { break }
            for index in max(1, bad - window)...min(smooth.count - 2, bad + 1 + window) {
                smooth[index] = original[index]
            }
            window += 2
        }
        guard firstBlockedSegment(smooth, in: space) == nil else { return line }
        var rounded = line
        rounded.points = Array(line.points[..<start]) + smooth.map(CodableVector3.init)
        return rounded
    }

    /// Index of the first segment of `points` that meets a wall, a closed body, or a table top, or leaves the room.
    private static func firstBlockedSegment(_ points: [SIMD3<Float>], in space: AirflowSpace) -> Int? {
        points.indices.dropLast().first { index in
            guard space.isUsable(points[index + 1]) else { return true }
            return space.trace(from: points[index], to: points[index + 1]) != .clear
        }
    }
}
