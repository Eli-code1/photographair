import Foundation
import IndoorAirMapperCore

/// Counts per stage of the pipeline since it was last started, for the device self test and
/// diagnostics. Only numbers, never image data.
struct HVACPipelineStats: Equatable {
    /// Ticks that found a camera frame newer than the last one.
    var framesRead = 0
    var framesAnalyzed = 0
    var skipped: [HVACFrameDecision: Int] = [:]
    /// Analyzed frames whose results were dropped because positions could no longer be determined when they came back.
    var resultsDroppedAfterDetection = 0
    var rectanglesDetected = 0
    /// Task 57: dropped before the pictures and the tracker, on a window, a door, or an opening of
    /// the room model, and as a window or door frame by their size.
    var rectanglesDroppedOnOpenings = 0
    var rectanglesDroppedBySize = 0
    /// Task 59: per source, the rectangle search and the trained vent detector: frames, found,
    /// dropped on openings and by size, ingested, and milliseconds. `rectanglesDetected` and the
    /// two drops above stay those of the rectangle search; the counts below this line count both.
    var rectangleSource = HVACSourceStats()
    var detectorSource = HVACSourceStats()
    var rectanglesWithFourCornerHits = 0
    /// Task 136: also the sightings of the searches under a tap.
    var observationsIngested = 0
    /// Task 136, review 1, minor 6: the searches of the picture under a tap, the rectangles they found in their square,
    /// those at the finger, and those placed in the room. Not in the frame counts above.
    var tapSearches = 0
    var tapSearchFound = 0
    var tapSearchAtTheFinger = 0
    var tapSearchPlaced = 0
    /// Detections that ran on the main thread. Must stay 0 (spec §45).
    var detectionsOnMainThread = 0
    var detectionMilliseconds = RunningSummary()
    var raycastMilliseconds = RunningSummary()
    var thumbnailMilliseconds = RunningSummary()
    /// Task 41: per picture, once when it is saved or replaced.
    var classifyMilliseconds = RunningSummary()
    var featurePrintMilliseconds = RunningSummary()
    /// Distance between a raycast through the rectangle's image center and the center computed from
    /// the four corner hits. Recorded only while `recordsCenterCheck` is on (device self test).
    var centerCheckMeters = RunningSummary()
    var centerChecksWithinTolerance = 0
    /// The same check with the Vision y coordinate used as is, which is what a wrong mapping would do.
    var unflippedCenterCheckMeters = RunningSummary()
    static let centerCheckToleranceMeters = 0.10
    var savesSucceeded = 0
    var savesFailed = 0

    func skipCount(_ decision: HVACFrameDecision) -> Int {
        skipped[decision] ?? 0
    }

    /// Count, mean, and maximum without keeping every value.
    struct RunningSummary: Equatable {
        private(set) var count = 0
        private(set) var total = 0.0
        private(set) var maximum = 0.0

        var mean: Double? { count > 0 ? total / Double(count) : nil }

        mutating func add(_ value: Double) {
            guard value.isFinite else { return }
            count += 1
            total += value
            maximum = max(maximum, value)
        }
    }
}
