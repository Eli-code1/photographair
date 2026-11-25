import Foundation
import XCTest

/// How long a test waits for `pictureReview.tally` after opening Check pictures.
enum PictureCheckWait {
    /// The simulator reads text with its processor, three turns per picture, and the time depends on how busy the Mac is; a passing wait returns as soon as the tally shows.
    static let tally: TimeInterval = 180

    /// Task 88: a place that opens Review Pictures is usable once every picture has its answer of the checks. In the UI
    /// tests of `-seedPictureReview` it says "ready" (a greyed button reads as enabled to Xcode 27.1's test runner).
    @MainActor
    static func untilReady(_ entry: XCUIElement, timeout: TimeInterval = tally) -> Bool {
        QuickWait.until(timeout: timeout) { entry.exists && (entry.value as? String) == "ready" }
    }
}
