import XCTest
@testable import IndoorAirMapperCore

/// Task 137: when the camera screen shows its small spinner.
///
/// From the owner's iPad on 2026-11-28 (build 103): the CO2 sensor's camera screen read 0.000 in
/// its first three ticks while frames arrived, then the app drew its own picture (seen 0.508), so
/// the screen was black for about three seconds as it opened.
final class CameraPictureLoadingTests: XCTestCase {
    func testTheSpinnerShowsAsTheScreenOpensOnceAMomentHasPassed() {
        let loading = CameraPictureLoading()
        // A picture that is there at once never flashes a spinner.
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 0))
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: CameraPictureLoading.secondsBeforeShowing - 0.01))
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: CameraPictureLoading.secondsBeforeShowing))
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: 30))
    }

    func testABlackPictureKeepsTheSpinner() {
        var loading = CameraPictureLoading()
        loading.readView(brightness: 0.000)
        loading.readView(brightness: nil)
        loading.readView(brightness: .nan)
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: 2))
        XCTAssertFalse(loading.pictureShows)
    }

    func testTheFirstRealPictureEndsTheSpinner() {
        var loading = CameraPictureLoading()
        loading.readView(brightness: 0.000)
        loading.readView(brightness: 0.514)
        XCTAssertTrue(loading.pictureShows)
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 2))
    }

    /// A dark room still reads well above the line of the watch.
    func testTheSameLineAsTheWatchCountsAsBlack() {
        var dark = CameraPictureLoading()
        dark.readView(brightness: CameraPictureWatch.blackBelow)
        XCTAssertTrue(dark.pictureShows)
        var black = CameraPictureLoading()
        black.readView(brightness: CameraPictureWatch.blackBelow - 0.001)
        XCTAssertFalse(black.pictureShows)
    }

    /// The field case: three black ticks, then the app's own picture draws a frame.
    func testTheOwnPictureDrawingAFrameEndsTheSpinner() {
        var loading = CameraPictureLoading()
        for _ in 0..<3 { loading.readView(brightness: 0.000) }
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: 3.4))
        loading.ownPictureDrew()
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 3.5))
    }

    /// While the app draws its own picture, RealityKit's snapshot reads 0.000 under it (tick 4 of
    /// the field log), so it says nothing about what the user sees.
    func testAViewReadingWhileTheOwnPictureDrawsIsIgnored() {
        var loading = CameraPictureLoading()
        loading.ownPictureDrew()
        loading.readView(brightness: 0.000)
        XCTAssertTrue(loading.pictureShows)
    }

    func testAPictureThatTurnsBlackLaterBringsTheSpinnerBackUntilItShowsAgain() {
        var loading = CameraPictureLoading()
        loading.readView(brightness: 0.45)
        loading.readView(brightness: 0.001)
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: 20))
        loading.readView(brightness: 0.40)
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 21))
    }

    /// The own picture holds the last frame it drew. What the user sees is black only when frames
    /// stop: with frames arriving a black seen picture is the camera's own (a covered lens), and a
    /// spinner there would never end.
    func testASeenBlackOwnPictureShowsTheSpinnerOnlyWhileFramesDoNotArrive() {
        var live = CameraPictureLoading()
        live.ownPictureDrew()
        live.readSeen(brightness: 0.000, cameraIsLive: true)
        XCTAssertFalse(live.showsSpinner(secondsSinceOpen: 12))

        var stalled = CameraPictureLoading()
        stalled.ownPictureDrew()
        stalled.readSeen(brightness: 0.000, cameraIsLive: false)
        XCTAssertTrue(stalled.showsSpinner(secondsSinceOpen: 12))
        stalled.ownPictureDrew()
        XCTAssertFalse(stalled.showsSpinner(secondsSinceOpen: 13))
    }

    func testASeenReadingBeforeTheOwnPictureDrewChangesNothing() {
        var loading = CameraPictureLoading()
        loading.readSeen(brightness: 0.5, cameraIsLive: true)
        XCTAssertFalse(loading.pictureShows)
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: 1))
    }

    /// Readings come quicker than the watch's ticks while the spinner may show, so it goes soon
    /// after the picture comes, and stop once the picture shows.
    func testReadingsComeOnlyWhileThePictureIsNotShowing() {
        var loading = CameraPictureLoading()
        XCTAssertTrue(loading.wantsReadings)
        XCTAssertLessThan(CameraPictureLoading.secondsBetweenReadings, CameraPictureWatch.secondsWhileWatching)
        loading.readView(brightness: 0.5)
        XCTAssertFalse(loading.wantsReadings)
        loading.readView(brightness: 0.0)
        XCTAssertTrue(loading.wantsReadings)
    }
}
