import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 102, review must-fix 1. Eli's own build 97 flow: launch, a scan 22 seconds later that runs a few minutes, then
/// Check Pictures. The pass's 120 second wait for the people model kept counting while the camera gate held the model's
/// practice, so after the scan every check answered at once that the model was missing, and Review Pictures showed
/// "didn't finish checking" the moment it opened instead of after 5 seconds. Time a camera screen shows never counts,
/// and a check from Review Pictures itself never takes that shortcut.
final class PeopleModelWaitTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    func testTimeWithACameraScreenShowingNeverCountsAsWaiting() {
        var clock = ModelWaitClock(start: start)
        clock.tick(now: start + 22, cameraRuns: false)
        // A four minute scan, looked at every quarter second as the pass does.
        var now = start + 22
        while now < start + 262 {
            now += 0.25
            clock.tick(now: now, cameraRuns: true)
        }
        XCTAssertEqual(clock.countedSeconds, 22, accuracy: 0.01)
        XCTAssertFalse(clock.isPastTheLongestWait, "the scan doesn't count")
        clock.tick(now: now + 98, cameraRuns: false)
        XCTAssertEqual(clock.countedSeconds, 120, accuracy: 0.01)
        XCTAssertFalse(clock.isPastTheLongestWait, "120 s counted is the limit itself")
        clock.tick(now: now + 99, cameraRuns: false)
        XCTAssertTrue(clock.isPastTheLongestWait)
    }

    func testOnlyTheLookAheadTakesTheShortcutAfterTheLongestWait() {
        XCTAssertTrue(PicturePrecheckRule.answersAtOnceThatTheModelIsMissing(waitedTooLong: true, forReviewPictures: false))
        XCTAssertFalse(PicturePrecheckRule.answersAtOnceThatTheModelIsMissing(waitedTooLong: true, forReviewPictures: true),
                       "Review Pictures waits; its own 5 seconds free the screen")
        XCTAssertFalse(PicturePrecheckRule.answersAtOnceThatTheModelIsMissing(waitedTooLong: false, forReviewPictures: false))
    }

    /// The whole flow: long scan, the camera stops, Review Pictures opens, 5 seconds, then the answers.
    func testALongScanThenReviewPicturesGetsItsFiveSecondsAndThenTheAnswers() {
        // The pass waited 22 s before the scan and the whole scan: still not past the longest wait.
        var clock = ModelWaitClock(start: start)
        clock.tick(now: start + 22, cameraRuns: false)
        clock.tick(now: start + 322, cameraRuns: true)
        let waitedTooLong = clock.isPastTheLongestWait
        XCTAssertFalse(waitedTooLong)
        XCTAssertFalse(PicturePrecheckRule.answersAtOnceThatTheModelIsMissing(waitedTooLong: waitedTooLong, forReviewPictures: true))
        // Review Pictures opened: nothing shows as unfinished before its 5 seconds, even with no answer yet.
        XCTAssertFalse(PictureReview.showsUnfinishedNotice(timeIsUp: false, checkEnded: false, withoutAnAnswer: 37))
        XCTAssertTrue(PictureReview.showsUnfinishedNotice(timeIsUp: true, checkEnded: false, withoutAnAnswer: 37))
        // The model came 3 seconds later and the checks answered every picture: the notice goes.
        XCTAssertFalse(PictureReview.showsUnfinishedNotice(timeIsUp: true, checkEnded: true, withoutAnAnswer: 0))
    }

    /// Review should-fix 2: the notice is worked out again when the screen's own check ends, so it goes once every
    /// picture has its answer, and shows when the check ended early with pictures still unanswered.
    func testTheUnfinishedNoticeFollowsWhatIsStillWithoutAnAnswer() {
        XCTAssertTrue(PictureReview.showsUnfinishedNotice(timeIsUp: false, checkEnded: true, withoutAnAnswer: 2))
        XCTAssertFalse(PictureReview.showsUnfinishedNotice(timeIsUp: true, checkEnded: true, withoutAnAnswer: 0))
        XCTAssertFalse(PictureReview.showsUnfinishedNotice(timeIsUp: false, checkEnded: false, withoutAnAnswer: 0))
    }
}
