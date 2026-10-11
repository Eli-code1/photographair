import XCTest
@testable import IndoorAirMapperCore

/// When the picture of the camera view counts as black.
///
/// From the owner's iPad on 2026-09-29: in every black case the view read a brightness of
/// 0.000 in every tick while the session delivered frames 0.05 s old. A lit room reads 0.3 to
/// 0.6. A view whose camera delivers no frames is black for another reason, and a picture of
/// the app's own would be black too.
final class CameraPictureWatchTests: XCTestCase {
    func testThreeBlackTicksWithFreshFramesMakeThePictureBlack() {
        var watch = CameraPictureWatch()
        XCTAssertNil(watch.observe(brightness: 0.000, cameraIsLive: true))
        XCTAssertNil(watch.observe(brightness: 0.000, cameraIsLive: true))
        XCTAssertEqual(watch.verdict, .watching)
        XCTAssertEqual(watch.observe(brightness: 0.000, cameraIsLive: true), .black)
        XCTAssertEqual(watch.verdict, .black)
    }

    func testABrightTickAmongTheFirstMakesThePictureFine() {
        var watch = CameraPictureWatch()
        XCTAssertNil(watch.observe(brightness: 0.001, cameraIsLive: true))
        XCTAssertEqual(watch.observe(brightness: 0.514, cameraIsLive: true), .fine)
    }

    /// A black verdict stays: the app already draws its own picture. A fine one does not (task 63,
    /// below).
    func testABlackVerdictStaysOnceItIsGiven() {
        var black = CameraPictureWatch()
        for _ in 0..<3 { _ = black.observe(brightness: 0, cameraIsLive: true) }
        XCTAssertNil(black.observe(brightness: 0.5, cameraIsLive: true))
        XCTAssertEqual(black.verdict, .black)
    }

    func testATickWithoutFreshFramesDoesNotCount() {
        // The camera stalled for a moment (seen in the field: frames 1.0 s old for 5 s).
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0, cameraIsLive: true)
        XCTAssertNil(watch.observe(brightness: 0, cameraIsLive: false))
        XCTAssertNil(watch.observe(brightness: 0, cameraIsLive: true))
        XCTAssertEqual(watch.observe(brightness: 0, cameraIsLive: true), .black)
    }

    func testATickWithoutAReadingDoesNotCount() {
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0, cameraIsLive: true)
        _ = watch.observe(brightness: 0, cameraIsLive: true)
        XCTAssertNil(watch.observe(brightness: nil, cameraIsLive: true))
        XCTAssertEqual(watch.verdict, .watching)
    }

    func testTheLimitItselfIsNotBlack() {
        var watch = CameraPictureWatch()
        XCTAssertEqual(watch.observe(brightness: CameraPictureWatch.blackBelow, cameraIsLive: true), .fine)
        XCTAssertEqual(CameraPictureWatch.blackBelow, 0.02)
        XCTAssertEqual(CameraPictureWatch.ticksToJudge, 3)
    }

    func testAViewThatWasBlackBeforeIsBlackAtOnce() {
        // The kept camera view of a room shows the same picture when the screen opens again.
        let watch = CameraPictureWatch(knownBlack: true)
        XCTAssertEqual(watch.verdict, .black)
    }

    /// Review A, M6: a picture that was fine can turn black later in the same opening (the iPad
    /// was locked during annotation), so the watch judges again when the app is active again.
    func testAFinePictureIsWatchedAgainAndCanTurnBlack() {
        var watch = CameraPictureWatch()
        XCTAssertEqual(watch.observe(brightness: 0.4, cameraIsLive: true), .fine)
        watch.watchAgain()
        XCTAssertEqual(watch.verdict, .watching)
        XCTAssertNil(watch.observe(brightness: 0, cameraIsLive: true))
        XCTAssertNil(watch.observe(brightness: 0, cameraIsLive: true))
        XCTAssertEqual(watch.observe(brightness: 0, cameraIsLive: true), .black)
    }

    func testBlackTicksBeforeWatchingAgainDoNotCount() {
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0, cameraIsLive: true)
        _ = watch.observe(brightness: 0, cameraIsLive: true)
        watch.watchAgain()
        XCTAssertNil(watch.observe(brightness: 0, cameraIsLive: true), "two black ticks before do not count")
        XCTAssertEqual(watch.verdict, .watching)
    }

    func testABlackVerdictStaysWhenWatchedAgain() {
        // The app already draws its own picture; it does not go back to a black one.
        var watch = CameraPictureWatch(knownBlack: true)
        watch.watchAgain()
        XCTAssertEqual(watch.verdict, .black)
    }
    // Task 63 (field finding 22): the view ticks every second while the watch has no verdict, so
    // a black picture is judged within about 3 s; every 3 s while fine, every 10 s once black.

    func testTheViewTicksEverySecondWhileTheWatchHasNoVerdict() {
        let watch = CameraPictureWatch()
        XCTAssertEqual(watch.verdict, .watching)
        XCTAssertEqual(watch.secondsToNextTick, 1)
    }

    func testTheViewTicksEveryThreeSecondsWhileThePictureIsFine() {
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0.4, cameraIsLive: true)
        XCTAssertEqual(watch.verdict, .fine)
        XCTAssertEqual(watch.secondsToNextTick, 3)
    }

    func testTheViewTicksEveryTenSecondsOnceThePictureIsBlack() {
        XCTAssertEqual(CameraPictureWatch(knownBlack: true).secondsToNextTick, 10)
        var watch = CameraPictureWatch()
        for _ in 0..<3 { _ = watch.observe(brightness: 0, cameraIsLive: true) }
        XCTAssertEqual(watch.verdict, .black)
        XCTAssertEqual(watch.secondsToNextTick, 10)
    }

    func testTheViewTicksEverySecondAgainWhenTheWatchIsAskedToWatchAgain() {
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0.4, cameraIsLive: true)
        watch.watchAgain()
        XCTAssertEqual(watch.secondsToNextTick, 1)
    }

    func testTicksWithoutFreshFramesKeepTheScheduleAtOneSecond() {
        // Round 2 of the confirmSheet self test: frames 1.85 s old; such ticks give no verdict.
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0, cameraIsLive: false)
        XCTAssertEqual(watch.secondsToNextTick, 1)
    }

    func testTheScheduleValues() {
        XCTAssertEqual(CameraPictureWatch.secondsWhileWatching, 1)
        XCTAssertEqual(CameraPictureWatch.secondsWhileFine, 3)
        XCTAssertEqual(CameraPictureWatch.secondsWhileBlack, 10)
    }

    // Task 63, ruling B: field finding 22 had a fine picture (round 1) go black at tick 9 while
    // the sheet of round 2 opened; the fine verdict was final, so the black was never judged.

    func testALiveBlackTickWhileFineMakesTheWatchWatchAgain() {
        var watch = CameraPictureWatch()
        XCTAssertEqual(watch.observe(brightness: 0.4, cameraIsLive: true), .fine)
        XCTAssertNil(watch.observe(brightness: 0.003, cameraIsLive: true))
        XCTAssertEqual(watch.verdict, .watching)
        XCTAssertEqual(watch.secondsToNextTick, 1)
    }

    func testThreeBlackTicksInARowAfterAFinePictureMakeItBlack() {
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0.4, cameraIsLive: true)
        XCTAssertNil(watch.observe(brightness: 0.003, cameraIsLive: true))
        XCTAssertNil(watch.observe(brightness: 0.003, cameraIsLive: true))
        XCTAssertEqual(watch.observe(brightness: 0.003, cameraIsLive: true), .black)
        XCTAssertEqual(watch.verdict, .black)
    }

    func testABrightTickAfterTheChallengeMakesThePictureFineAgain() {
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0.4, cameraIsLive: true)
        _ = watch.observe(brightness: 0, cameraIsLive: true)
        XCTAssertEqual(watch.observe(brightness: 0.4, cameraIsLive: true), .fine)
        // The count starts again: two black ticks from before do not count.
        _ = watch.observe(brightness: 0, cameraIsLive: true)
        _ = watch.observe(brightness: 0, cameraIsLive: true)
        XCTAssertEqual(watch.verdict, .watching)
    }

    func testABlackTickWithoutFreshFramesDoesNotChallengeAFinePicture() {
        // A camera that stalls makes any picture black (round 2: frames 1.85 s old).
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0.4, cameraIsLive: true)
        XCTAssertNil(watch.observe(brightness: 0, cameraIsLive: false))
        XCTAssertNil(watch.observe(brightness: nil, cameraIsLive: true))
        XCTAssertEqual(watch.verdict, .fine)
    }

    func testBrightTicksWhileFineChangeNothing() {
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0.4, cameraIsLive: true)
        XCTAssertNil(watch.observe(brightness: 0.5, cameraIsLive: true))
        XCTAssertEqual(watch.verdict, .fine)
    }

    // Task 63: the recorder says when the picture is found fine again after it was watched again.

    func testTheFirstFineVerdictIsNotFoundAgain() {
        var watch = CameraPictureWatch()
        XCTAssertFalse(watch.isFoundFineAgain)
        _ = watch.observe(brightness: 0.4, cameraIsLive: true)
        XCTAssertFalse(watch.isFoundFineAgain)
    }

    func testAFinePictureAfterWatchAgainIsFoundFineAgain() {
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0.4, cameraIsLive: true)
        watch.watchAgain()
        XCTAssertFalse(watch.isFoundFineAgain, "no verdict yet")
        XCTAssertEqual(watch.observe(brightness: 0.4, cameraIsLive: true), .fine)
        XCTAssertTrue(watch.isFoundFineAgain)
    }

    func testAFinePictureAfterABlackTickIsFoundFineAgain() {
        var watch = CameraPictureWatch()
        _ = watch.observe(brightness: 0.4, cameraIsLive: true)
        _ = watch.observe(brightness: 0, cameraIsLive: true)
        XCTAssertEqual(watch.observe(brightness: 0.4, cameraIsLive: true), .fine)
        XCTAssertTrue(watch.isFoundFineAgain)
    }
}
