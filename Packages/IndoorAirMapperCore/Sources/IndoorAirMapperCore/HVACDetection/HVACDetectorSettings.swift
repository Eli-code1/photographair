import Foundation

/// Task 59, task 80: the trained vent detector, a second source of candidate boxes next to the
/// rectangle search, on by default since task 60 (`FeatureFlags.ventDetector`). Since task 80 it is
/// RF-DETR Nano trained on upright pictures of many buildings (docs/VENT-DETECTOR.md); until build
/// 92 it was a six-shape Create ML model. Its boxes are judged by the rest of the scorer as every
/// candidate is. Its best confidence gives points by degree (`confidenceForNoPoints` to
/// `confidenceForAllPoints`), never points against.
public enum HVACDetectorSettings {
    /// The title of the switch in Settings, Diagnostics.
    public static let switchTitle = "Trained vent detector"

    /// Boxes below this confidence are not taken. Task 80: the lowest cutoff whose wrong boxes stay at
    /// or under 6 per 100 validation pictures (the shipping model: 97 of 133 vents found, 5.4 wrong per
    /// 100 pictures), never chosen on the test buildings (ledger 2026-11-24).
    public static let minimumConfidence: Float = 0.5

    /// Task 60: the points of the detector's best confidence for a candidate, a straight line from
    /// none to all. Task 80: none at the cutoff (0.5), all at 0.75, where the shipping model's wrong
    /// boxes fall under 1 per 100 validation pictures (0.9). Until build 92 the six-shape
    /// model's numbers were 0.5 and 0.9. No points against: a candidate it never saw loses nothing.
    public static let confidenceForNoPoints = 0.5
    public static let confidenceForAllPoints = 0.75
    public static let detectorPoints = 20
    /// Task 67: the detector's points do not count when the candidate's look is under this. The
    /// controller's number (2026-10-11) from review C: the drum pedals were a floor register to the
    /// detector 26 times at 0.98 with a look of 0.16; every confirmed vent there had 0.85 or more.
    /// Without a look the points count as before.
    public static let minimumLookForPoints = 0.3

    /// The six labels of the six-shape model (builds 54 to 92), read from older files; the model of build 93 on has
    /// one class and gives no label. In the order the brief named them. The model's own order is
    /// alphabetical; only the words count.
    public static let labels = ["square", "round", "slot", "floor", "wall", "fan"]

    /// The shape of a label; nil for a word the model does not have.
    public static func shape(forLabel label: String) -> HVACCandidateShape? {
        switch label {
        case "square": return .square
        case "round": return .round
        case "slot": return .slot
        case "floor": return .floor
        case "wall": return .wall
        case "fan": return .fan
        default: return nil
        }
    }
}

/// Task 59: what one source of candidates did since the pipeline was started: the frames it ran
/// on, what it found, what was dropped on openings and by size before the tracker, what reached the
/// tracker, and its milliseconds per frame. Only numbers, never image data.
public struct HVACSourceStats: Equatable, Sendable {
    public private(set) var frames = 0
    public private(set) var found = 0
    public private(set) var droppedOnOpenings = 0
    public var droppedBySize = 0
    public var ingested = 0
    private var millisecondsCount = 0
    private var millisecondsTotal = 0.0
    public private(set) var maximumMilliseconds = 0.0

    public init() {}

    public var dropped: Int { droppedOnOpenings + droppedBySize }
    public var meanMilliseconds: Double? { millisecondsCount > 0 ? millisecondsTotal / Double(millisecondsCount) : nil }

    /// `found` counts what the search reported, the boxes dropped on openings included.
    public mutating func addFrame(found: Int, droppedOnOpenings: Int, milliseconds: Double) {
        frames += 1
        self.found += found
        self.droppedOnOpenings += droppedOnOpenings
        guard milliseconds.isFinite else { return }
        millisecondsCount += 1
        millisecondsTotal += milliseconds
        maximumMilliseconds = max(maximumMilliseconds, milliseconds)
    }

    /// The line of the device self test `hvac`, one per source. The detector's line ends with the
    /// time its model took to load, once per app life.
    public func selfTestLine(_ source: HVACCandidateSource, modelLoadMilliseconds: Double?) -> String {
        var line = "hvac source=\(source.rawValue) frames=\(frames) found=\(found) dropped=\(dropped) "
            + "droppedOnOpenings=\(droppedOnOpenings) droppedBySize=\(droppedBySize) ingested=\(ingested) "
            + "ms mean=\(Self.format(meanMilliseconds)) max=\(Self.format(millisecondsCount > 0 ? maximumMilliseconds : nil))"
        if source == .detector {
            line += " modelLoadMs=\(modelLoadMilliseconds.map { String(Int($0.rounded())) } ?? "none")"
        }
        return line
    }

    /// The flight recorder's one line per scan while the detector is on. Review of task 96, M2: `ventModel=unavailable`
    /// when the vent model failed to load, so a scan without outlines says why (no screen says it: the rectangle search
    /// still outlines and offers nothing by itself).
    public static func scanLine(rectangles: HVACSourceStats, detector: HVACSourceStats, modelLoadMilliseconds: Double?, modelUnavailable: Bool = false) -> String {
        "vent detector scan frames=\(detector.frames) found=\(detector.found) dropped=\(detector.dropped) ingested=\(detector.ingested) "
            + "ms mean=\(format(detector.meanMilliseconds)) max=\(format(detector.millisecondsCount > 0 ? detector.maximumMilliseconds : nil)) "
            + "modelLoadMs=\(modelLoadMilliseconds.map { String(Int($0.rounded())) } ?? "none")\(modelUnavailable ? " ventModel=unavailable" : ""); "
            + "rectangles frames=\(rectangles.frames) found=\(rectangles.found) dropped=\(rectangles.dropped)"
    }

    private static func format(_ value: Double?) -> String {
        value.map { String(format: "%.1f", $0) } ?? "none"
    }
}
