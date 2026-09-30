import Foundation

/// How the device self test `ownPicture` judges the app's own camera picture. What the user
/// sees is a snapshot of the screen region of the camera view, not of the view alone: a
/// picture that the app draws under the view is not in a snapshot of the view.
///
/// Three things must hold: the user sees a picture, it is the camera image in the right place
/// (a coarse grid of brightness on screen agrees with the camera image turned and cut through
/// the display transform of the frame), and a point placed at the cross is drawn at the cross.
public enum OwnPictureCheck {
    /// Pearson correlation of the two grids. A shift or a turn of the picture brings it down
    /// to near 0, upside down it is negative. A judgment: 0.6 leaves room for the difference
    /// between the tone of the screen and of the raw camera image.
    public static let agreementAtLeast = 0.6
    /// A point placed at the cross and drawn at most this far from the middle of the view,
    /// in points. The reticle is 44 points across.
    public static let crossLimitPoints = 6.0

    /// Nil when the grids differ in size or one of them has no contrast to compare.
    public static func agreement(_ first: [Double], _ second: [Double]) -> Double? {
        guard first.count == second.count, first.count > 1 else { return nil }
        let count = Double(first.count)
        let meanFirst = first.reduce(0, +) / count
        let meanSecond = second.reduce(0, +) / count
        var product = 0.0, squaresFirst = 0.0, squaresSecond = 0.0
        for (a, b) in zip(first, second) {
            product += (a - meanFirst) * (b - meanSecond)
            squaresFirst += (a - meanFirst) * (a - meanFirst)
            squaresSecond += (b - meanSecond) * (b - meanSecond)
        }
        guard squaresFirst > 1e-12, squaresSecond > 1e-12 else { return nil }
        return product / (squaresFirst * squaresSecond).squareRoot()
    }

    /// What went wrong, in words for the self test output. Empty when the picture passes.
    public static func failures(seenBrightness: Double?, agreement: Double?, crossOffsetPoints: Double?) -> [String] {
        var failures: [String] = []
        if (seenBrightness ?? 0) <= CameraPictureWatch.blackBelow {
            failures.append("the screen shows no picture")
        }
        if (agreement ?? -1) < agreementAtLeast {
            failures.append("the picture on screen is not the camera image in its place")
        }
        if (crossOffsetPoints ?? .infinity) > crossLimitPoints {
            failures.append("a point placed at the cross is not drawn at the cross")
        }
        return failures
    }
}
