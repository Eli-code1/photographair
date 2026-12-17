import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 102. Build 97 on the owner's iPad: the people model's load failed once, during the scan, and that was final for the
/// launch, so every picture became "couldn't check". A failed load is tried again when the camera stops, when a pass
/// starts and when someone opens Review Pictures, three attempts in all, and never while a camera screen shows; the load
/// and its practice wait for the camera to stop.
final class PeopleModelRetryTests: XCTestCase {
    private typealias Rule = PicturePrecheckRule

    func testAFailedLoadIsTriedAgainAtEachMomentWithTheCameraOff() {
        XCTAssertEqual(Rule.peopleModelLoadAttempts, 3)
        for moment in Rule.PeopleModelMoment.allCases {
            XCTAssertTrue(Rule.triesThePeopleModelAgain(at: moment, failed: true, attempts: 1, cameraRuns: false), "\(moment)")
            XCTAssertTrue(Rule.triesThePeopleModelAgain(at: moment, failed: true, attempts: 2, cameraRuns: false), "\(moment)")
        }
        XCTAssertEqual(Set(Rule.PeopleModelMoment.allCases), [.cameraStopped, .passStarts, .reviewPicturesOpened])
    }

    func testItNeverLoopsAndNeverRunsBesideTheCamera() {
        XCTAssertFalse(Rule.triesThePeopleModelAgain(at: .passStarts, failed: true, attempts: 3, cameraRuns: false), "three loads by themselves")
        XCTAssertFalse(Rule.triesThePeopleModelAgain(at: .cameraStopped, failed: true, attempts: 3, cameraRuns: false))
        XCTAssertFalse(Rule.triesThePeopleModelAgain(at: .reviewPicturesOpened, failed: true, attempts: 1, cameraRuns: true))
        XCTAssertFalse(Rule.triesThePeopleModelAgain(at: .cameraStopped, failed: false, attempts: 1, cameraRuns: false), "only a failed load")
    }

    /// Review should-fix 3: the three loads by themselves can all go in the minute after a scan, so opening Review
    /// Pictures always gets its own try (a person's tap each time, so it can't loop).
    func testOpeningReviewPicturesAlwaysGetsItsOwnTry() {
        XCTAssertTrue(Rule.triesThePeopleModelAgain(at: .reviewPicturesOpened, failed: true, attempts: 3, cameraRuns: false))
        XCTAssertTrue(Rule.triesThePeopleModelAgain(at: .reviewPicturesOpened, failed: true, attempts: 9, cameraRuns: false))
    }

    /// The places say "couldn't check" for a missing model only once Review Pictures' own try failed, never while it
    /// still loads, will be tried again, or before anyone opened Review Pictures.
    func testThePeopleModelCountsAsUnavailableOnlyAfterReviewPicturesOwnTryFailed() {
        XCTAssertFalse(Rule.peopleModelGaveUp(loaded: false, failed: false, triedFromReviewPictures: true), "loading")
        XCTAssertFalse(Rule.peopleModelGaveUp(loaded: false, failed: true, triedFromReviewPictures: false),
                       "every load by itself failed, but nobody opened Review Pictures yet")
        XCTAssertTrue(Rule.peopleModelGaveUp(loaded: false, failed: true, triedFromReviewPictures: true))
        XCTAssertFalse(Rule.peopleModelGaveUp(loaded: true, failed: false, triedFromReviewPictures: true), "a late load counts")
    }

    /// Second review minor 1: "couldn't check" speaks only of the latest Review Pictures try. Review Pictures opened while
    /// load 1 ran (its try), load 1 failed, then a scan, and the camera stopping started load 2: that load is the iPad's
    /// own, so if it fails too the room card says "Checking" until Review Pictures has tried again.
    func testAnAutomaticLoadClearsReviewPicturesOldTry() {
        XCTAssertTrue(Rule.reviewPicturesTried(at: .reviewPicturesOpened, before: false, startedALoad: false, loaded: false, failed: false),
                      "opened while a load runs: that load is its try")
        XCTAssertFalse(Rule.reviewPicturesTried(at: .cameraStopped, before: true, startedALoad: true, loaded: false, failed: false),
                       "a load by itself started: the old try no longer counts")
        XCTAssertFalse(Rule.reviewPicturesTried(at: .passStarts, before: true, startedALoad: true, loaded: false, failed: false))
        XCTAssertTrue(Rule.reviewPicturesTried(at: .cameraStopped, before: true, startedALoad: false, loaded: false, failed: true),
                      "nothing new started, so the try still stands")
        XCTAssertTrue(Rule.reviewPicturesTried(at: .reviewPicturesOpened, before: false, startedALoad: true, loaded: false, failed: false),
                      "Review Pictures' own retry")
        XCTAssertFalse(Rule.peopleModelGaveUp(loaded: false, failed: true, triedFromReviewPictures:
            Rule.reviewPicturesTried(at: .cameraStopped, before: true, startedALoad: true, loaded: false, failed: false)),
                       "load 2 failed too: still Checking until Review Pictures opens again")
    }

    /// Second review minor 1, the smaller point: opening Review Pictures with a failed model and no new load (a camera
    /// screen shows) is no try.
    func testReviewPicturesOpeningWithNoLoadIsNoTry() {
        XCTAssertFalse(Rule.reviewPicturesTried(at: .reviewPicturesOpened, before: false, startedALoad: false, loaded: false, failed: true))
        XCTAssertTrue(Rule.reviewPicturesTried(at: .reviewPicturesOpened, before: true, startedALoad: false, loaded: false, failed: true),
                      "an earlier try still stands")
    }

    /// Review should-fix 3: the count starts again when the app comes back to the front after 5 minutes or more away, so
    /// one bad minute doesn't last the days the iPad keeps the app alive.
    func testAFreshRoundOfLoadsAfterFiveMinutesAway() {
        XCTAssertEqual(Rule.freshLoadsAfterSecondsAway, 300)
        XCTAssertFalse(Rule.startsAFreshRoundOfLoads(secondsAway: 299))
        XCTAssertTrue(Rule.startsAFreshRoundOfLoads(secondsAway: 300))
        XCTAssertFalse(Rule.startsAFreshRoundOfLoads(secondsAway: nil), "never went away")
    }

    /// Review minor 2: after a failed load with no pass running, the places still say the pictures are being checked,
    /// since the model will be tried again (Review Pictures always tries); only a model given up on stops that.
    func testThePlacesSayCheckingWhileTheModelWillBeTriedAgain() {
        XCTAssertTrue(Rule.checkGoesOn(passRuns: true, modelLoads: false, modelFailed: false, gaveUp: false))
        XCTAssertTrue(Rule.checkGoesOn(passRuns: false, modelLoads: true, modelFailed: false, gaveUp: false))
        XCTAssertTrue(Rule.checkGoesOn(passRuns: false, modelLoads: false, modelFailed: true, gaveUp: false))
        XCTAssertFalse(Rule.checkGoesOn(passRuns: false, modelLoads: false, modelFailed: true, gaveUp: true))
        XCTAssertFalse(Rule.checkGoesOn(passRuns: false, modelLoads: false, modelFailed: false, gaveUp: false), "nothing runs")
    }

    // MARK: The camera gate

    func testTheLoadWaitsWhileACameraScreenShows() {
        let gate = CameraOffGate()
        gate.setCameraRuns(true)
        XCTAssertTrue(gate.cameraRuns)
        let passed = expectation(description: "the load went on once the camera stopped")
        let went = OSAllocatedFlag()
        DispatchQueue.global().async {
            let waited = gate.waitUntilTheCameraIsOff()
            XCTAssertTrue(waited, "it says it waited")
            went.set()
            passed.fulfill()
        }
        usleep(100_000)
        XCTAssertFalse(went.isSet, "held while the camera runs")
        gate.setCameraRuns(false)
        wait(for: [passed], timeout: 5)
    }

    func testWithTheCameraOffTheLoadGoesOnAtOnce() {
        let gate = CameraOffGate()
        XCTAssertFalse(gate.cameraRuns)
        XCTAssertFalse(gate.waitUntilTheCameraIsOff(), "nothing to wait for")
    }

    private final class OSAllocatedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }
}
