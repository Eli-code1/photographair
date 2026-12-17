import Foundation

/// Task 84 (the owner, 2026-11-24: the people check held back 56 of their room pictures and none showed a person; "consider if
/// there are better already built models than the app jank ones"). The people check of Check Pictures is RF-DETR Nano
/// with its standard COCO weights (Roboflow, Apache 2.0), on the iPad, in place of Apple's five people requests.
///
/// Measured on this Mac with this exact code and model (ledger 2026-11-24; the cutoff was fixed before the iPad build):
/// on 1,000 Open Images photos with a human-verified person it caught 981 (Apple's check 955); it held back 82 of 2,294
/// home pictures, most of them with a real person in a mirror, feet at the edge or a poster of a person (Apple's check
/// 291); and 1 of 172 of the owner's room pictures (Apple's check 34, none with a person). No picture was left unchecked.
///
/// The picture is looked at as it is and turned a quarter both ways, as before: a scan picture is the camera's own
/// landscape image, so a person in it may lie on their side. A person anywhere at `minimumConfidence` or more counts.
public enum PicturePersonRule {
    /// Fixed before the iPad build from the measurement above, never tuned to the owner's rooms.
    public static let minimumConfidence: Float = 0.5
    /// RF-DETR numbers the COCO classes from 1; "person" is 1.
    public static let personClass = 1
    /// The four looks, in clockwise quarter turns: as it is, a quarter both ways, then upside down (a scan picture taken
    /// with the iPad held landscape the other way round is upside down; review of 2026-11-24).
    /// Task 88 (code audit H3): the one list both checks use (`PictureLooks`).
    public static let quarterTurns = PictureLooks.quarterTurns

    /// The best person confidence: the sigmoid of the largest person logit among the model's queries. Nil when the
    /// answer can't be trusted (no queries, or any person logit that isn't a finite number): the caller must then treat the
    /// picture as not checked (no answer), never as "no people" (review of 2026-11-24).
    public static func bestPersonConfidence(personLogits: [Float]) -> Float? {
        // Task 102: the same test as `unusableAnswer`, so the flight recorder's reason always matches.
        guard unusableAnswer(personLogits: personLogits) == nil, let best = personLogits.max() else { return nil }
        return 1 / (1 + exp(-best))
    }

    /// Task 102: why an answer can't be used, in numbers, for the flight recorder; nil when it can. "4 of 300 person
    /// scores were not finite (4 not a number, 0 infinite)".
    public static func unusableAnswer(personLogits: [Float]) -> String? {
        guard !personLogits.isEmpty else { return "the answer had no person scores" }
        let notANumber = personLogits.filter(\.isNaN).count
        let infinite = personLogits.filter(\.isInfinite).count
        guard notANumber + infinite > 0 else { return nil }
        return "\(notANumber + infinite) of \(personLogits.count) person scores were not finite (\(notANumber) not a number, \(infinite) infinite)"
    }

    /// True when any of the looks found a person.
    public static func showsPeople(bestConfidences: [Float]) -> Bool {
        bestConfidences.contains { $0 >= minimumConfidence }
    }
}
