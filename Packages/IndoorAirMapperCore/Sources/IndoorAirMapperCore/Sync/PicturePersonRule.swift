import Foundation

/// Task 84 (Eli, 2026-11-24: the people check held back 56 of his room pictures and none showed a person; "consider if
/// there are better already built models than the app jank ones"). The people check of Check Pictures is RF-DETR Nano
/// with its standard COCO weights (Roboflow, Apache 2.0), on the iPad, in place of Apple's five people requests.
///
/// Measured on this Mac before the change (ledger 2026-11-24; the rule and its cutoff were fixed before the iPad build):
/// on 1,000 Open Images photos with a human-verified person it caught 980 (Apple's check 955); it held back 74 of 2,294
/// home pictures, most of them with a real person in a mirror, feet at the edge or a poster of a person (Apple's check
/// 291); and 1 of 172 of Eli's room pictures (Apple's check 34, none with a person).
///
/// The picture is looked at as it is and turned a quarter both ways, as before: a scan picture is the camera's own
/// landscape image, so a person in it may lie on their side. A person anywhere at `minimumConfidence` or more counts.
public enum PicturePersonRule {
    /// Fixed before the iPad build from the measurement above, never tuned to the owner's rooms.
    public static let minimumConfidence: Float = 0.5
    /// RF-DETR numbers the COCO classes from 1; "person" is 1.
    public static let personClass = 1
    /// The three looks, in clockwise quarter turns.
    public static let quarterTurns = [0, 1, 3]

    /// The best person confidence among the model's queries: the sigmoid of the largest person logit.
    /// `logits` holds `queries` rows of `classes` values. Zero when the shape doesn't hold the person class.
    public static func bestPersonConfidence(logits: UnsafeBufferPointer<Float>, queries: Int, classes: Int) -> Float {
        guard classes > personClass, queries > 0, logits.count >= queries * classes else { return 0 }
        var best = -Float.infinity
        for query in 0..<queries {
            let value = logits[query * classes + personClass]
            if value.isFinite { best = max(best, value) }
        }
        return best.isFinite ? 1 / (1 + exp(-best)) : 0
    }

    /// True when any of the looks found a person.
    public static func showsPeople(bestConfidences: [Float]) -> Bool {
        bestConfidences.contains { $0 >= minimumConfidence }
    }
}
