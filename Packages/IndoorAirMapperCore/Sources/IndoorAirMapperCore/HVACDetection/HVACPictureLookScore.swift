import Foundation

/// Task 52: the numbers of the look. Task 57 set them again at a temperature of 50, measured on the
/// Mac (spike-mobileclip-dataset-report.md, task-57-report.md) on two sets: the owner's 77 candidate
/// pictures of two buildings (15 vents against 58 junk) and the synthetic set (35 pictures, 63
/// vents against 136 look-alikes boxed by eye, cropped at the app's margin of 0.6).
/// AUC of the shipped lists: 30 prompts at 100, 0.972 on the 77 (office 0.913) and 0.950 on the
/// synthetic set; 30 prompts at 50, 0.983 (office 0.935) and 0.955; the 34 prompts of task 57 at
/// 50, 0.984 (office 0.929) and 0.946. (The 0.99 once quoted here was the first spike's 17 prompts.)
/// Task b104: from build 88 the app makes no look (the model's license is for research only,
/// docs/MOBILECLIP.md). These points count only for a look a file of build 87 or before carries.
public enum HVACPictureLookScoreConstants {
    /// Measured: up to 25 for and 25 against.
    public static let points = 25
    /// One mapping with this look as its zero: points against below it, points for above it.
    /// Measured at 50: where vents and junk separate best, the largest mean over the two sets of
    /// the share of vents at or above it minus the share of junk at or above it (0.95 and 0.76).
    public static let lookForNoPoints: Double = 0.55
    /// Measured at 50: all points for at the vent median, the mean of the two sets' medians
    /// (0.907 on the 77, 0.954 synthetic). The lowest vent of the 77 had 0.57.
    public static let lookForAllPointsFor: Double = 0.93
    /// Measured at 50: all points against at the junk median, the mean of the two sets' medians
    /// (0.126 on the 77, 0.247 synthetic). The framed pictures of the 77 had 0.31 or less.
    public static let lookForAllPointsAgainst: Double = 0.19
}

/// The points of a look, how much a candidate's picture looked like an air vent to MobileCLIP, 0 to 1.
/// Task b104: only files of build 87 and before carry one; the softmax over the prompt vectors that
/// made it went with the model.
public enum HVACPictureLookScore {
    /// None at `lookForNoPoints`; straight up to `points` for at `lookForAllPointsFor`, and straight
    /// down to `points` against at `lookForAllPointsAgainst`. Rounded half away from zero, as the
    /// scorer rounds.
    public static func points(_ look: Double?) -> Int {
        guard let look, look.isFinite else { return 0 }
        let constants = HVACPictureLookScoreConstants.self
        let full = Double(constants.points)
        if look >= constants.lookForNoPoints {
            return Int((share(look, from: constants.lookForNoPoints, to: constants.lookForAllPointsFor) * full).rounded())
        }
        return -Int((share(look, from: constants.lookForNoPoints, to: constants.lookForAllPointsAgainst) * full).rounded())
    }

    /// 0 at `from`, 1 at `to`, straight in between, in either direction.
    private static func share(_ value: Double, from: Double, to: Double) -> Double {
        min(max((value - from) / (to - from), 0), 1)
    }
}
