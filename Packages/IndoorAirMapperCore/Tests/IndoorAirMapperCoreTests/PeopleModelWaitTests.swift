import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 102, review must-fix 1. The owner's own build 97 flow: launch, a scan 22 seconds later that runs a few minutes, then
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

    /// Second review minor 2: the time the app spends in the background doesn't count either, since the load is held
    /// then. First launch after an install (the load takes 90 s or more), the iPad locked after 20 s for 3 minutes: on
    /// the return the pass's first tick sees the whole gap, and only the 20 s may count.
    func testTimeInTheBackgroundNeverCountsAsWaiting() {
        var away = AwayTime()
        var clock = ModelWaitClock(start: start, awaySeconds: away.seconds(at: start))
        clock.tick(now: start + 20, cameraRuns: false, awaySeconds: away.seconds(at: start + 20))
        away.left(at: start + 20)
        // Suspended: no tick for 3 minutes; the first one after coming back sees the whole gap.
        XCTAssertEqual(away.cameBack(at: start + 200) ?? 0, 180, accuracy: 0.01)
        clock.tick(now: start + 200.25, cameraRuns: false, awaySeconds: away.seconds(at: start + 200.25))
        XCTAssertEqual(clock.countedSeconds, 20.25, accuracy: 0.01, "the 3 minutes away don't count")
        XCTAssertFalse(clock.isPastTheLongestWait)
    }

    /// A tick while the app is still away counts only the time before it left.
    func testATickWhileAwayCountsOnlyTheTimeBeforeLeaving() {
        var away = AwayTime()
        var clock = ModelWaitClock(start: start, awaySeconds: away.seconds(at: start))
        away.left(at: start + 10)
        clock.tick(now: start + 70, cameraRuns: false, awaySeconds: away.seconds(at: start + 70))
        XCTAssertEqual(clock.countedSeconds, 10, accuracy: 0.01)
        XCTAssertEqual(away.cameBack(at: start + 100) ?? 0, 90, accuracy: 0.01)
        clock.tick(now: start + 105, cameraRuns: false, awaySeconds: away.seconds(at: start + 105))
        XCTAssertEqual(clock.countedSeconds, 15, accuracy: 0.01)
        XCTAssertNil(away.cameBack(at: start + 106), "it wasn't away")
    }

    /// Going to the back twice before coming back keeps the first time it left.
    func testTheAwayTimeStartsWhenTheAppFirstLeaves() {
        var away = AwayTime()
        away.left(at: start + 10)
        away.left(at: start + 50)
        XCTAssertEqual(away.cameBack(at: start + 60) ?? 0, 50, accuracy: 0.01)
        XCTAssertEqual(away.seconds(at: start + 90), 50, accuracy: 0.01)
    }

    /// Second review minor 3: a retry can start within one look of a failure, so the wait never sees the failure. Each
    /// load gets its own wait: when the count of loads changes, the clock starts again from nothing, so the old load's
    /// time can't set the long wait flag for the new one.
    func testANewLoadGetsItsOwnWaitStart() {
        var clock = ModelWaitClock(start: start, attempt: 1)
        clock.tick(now: start + 110, cameraRuns: false, attempt: 1)
        XCTAssertEqual(clock.countedSeconds, 110, accuracy: 0.01)
        // Load 1 failed and load 2 started inside the same quarter second.
        clock.tick(now: start + 110.25, cameraRuns: false, attempt: 2)
        XCTAssertEqual(clock.countedSeconds, 0, accuracy: 0.01, "the new load's wait starts now")
        clock.tick(now: start + 125, cameraRuns: false, attempt: 2)
        XCTAssertEqual(clock.countedSeconds, 14.75, accuracy: 0.01)
        XCTAssertFalse(clock.isPastTheLongestWait, "130 s in all, but only 15 for this load")
    }
}
