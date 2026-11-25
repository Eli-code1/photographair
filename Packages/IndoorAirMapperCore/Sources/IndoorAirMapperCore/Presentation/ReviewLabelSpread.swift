import CoreGraphics

/// Moves labels of the 3D review apart on screen, so a vent label is never cut by another label.
/// Rects are screen rects in points, y down, in order of priority (nearest to the camera first):
/// a label keeps its place unless it covers one placed before it, then it moves up just enough.
public enum ReviewLabelSpread {
    public static let gapPoints: CGFloat = 2

    /// Task 103: the order to place labels in (indexes into the lists): the labels that keep their place first (a
    /// vent's, so it stays just above its own plate in every view), nearest first, then the others, nearest first.
    public static func placingOrder(depths: [Float], keepsPlace: [Bool]) -> [Int] {
        depths.indices.sorted { a, b in
            let keepA = a < keepsPlace.count && keepsPlace[a], keepB = b < keepsPlace.count && keepsPlace[b]
            if keepA != keepB { return keepA }
            if depths[a] != depths[b] { return depths[a] < depths[b] }
            return a < b
        }
    }

    /// How far to move each label up, in points, never negative.
    public static func upwardShifts(for rects: [CGRect]) -> [CGFloat] {
        var placed: [CGRect] = []
        return rects.map { rect in
            guard [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite) else { return 0 }
            var moved = rect
            var shift: CGFloat = 0
            // Each step clears one placed label, so the loop ends after at most `placed.count` steps.
            for _ in 0...placed.count {
                guard let blocker = placed.first(where: { $0.intersects(moved) }) else { break }
                let step = moved.maxY - blocker.minY + gapPoints
                shift += step
                moved = moved.offsetBy(dx: 0, dy: -step)
            }
            placed.append(moved)
            return shift
        }
    }
}
