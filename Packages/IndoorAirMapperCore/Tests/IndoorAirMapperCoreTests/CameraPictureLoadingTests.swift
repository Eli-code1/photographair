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
        loading.readView(brightness: 0.000, cameraIsLive: true)
        loading.readView(brightness: nil, cameraIsLive: true)
        loading.readView(brightness: .nan, cameraIsLive: true)
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: 2))
        XCTAssertFalse(loading.pictureShows)
    }

    func testTheFirstRealPictureEndsTheSpinner() {
        var loading = CameraPictureLoading()
        loading.readView(brightness: 0.000, cameraIsLive: true)
        loading.readView(brightness: 0.514, cameraIsLive: true)
        XCTAssertTrue(loading.pictureShows)
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 2))
    }

    /// A dark room still reads well above the line of the watch.
    func testTheSameLineAsTheWatchCountsAsBlack() {
        var dark = CameraPictureLoading()
        dark.readView(brightness: CameraPictureWatch.blackBelow, cameraIsLive: true)
        XCTAssertTrue(dark.pictureShows)
        var black = CameraPictureLoading()
        black.readView(brightness: CameraPictureWatch.blackBelow - 0.001, cameraIsLive: true)
        XCTAssertFalse(black.pictureShows)
    }

    /// The field case: three black ticks, then the app's own picture draws a frame.
    func testTheOwnPictureDrawingAFrameEndsTheSpinner() {
        var loading = CameraPictureLoading()
        for _ in 0..<3 { loading.readView(brightness: 0.000, cameraIsLive: true) }
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: 3.4))
        loading.ownPictureDrew()
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 3.5))
    }

    /// While the app draws its own picture, RealityKit's snapshot reads 0.000 under it (tick 4 of
    /// the field log), so it says nothing about what the user sees.
    func testAViewReadingWhileTheOwnPictureDrawsIsIgnored() {
        var loading = CameraPictureLoading()
        loading.ownPictureDrew()
        loading.readView(brightness: 0.000, cameraIsLive: true)
        XCTAssertTrue(loading.pictureShows)
    }

    /// Review 1 of task 137, Minor 1: once the picture has shown, one dark reading (a hand over the lens, a very dim
    /// room) never brings the spinner back over a live picture. Only two black readings in a row while frames don't
    /// arrive do.
    func testOnceShownOneDarkReadingNeverBringsTheSpinnerBack() {
        var loading = CameraPictureLoading()
        loading.readView(brightness: 0.45, cameraIsLive: true)
        loading.readView(brightness: 0.001, cameraIsLive: false)
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 20))
        loading.readView(brightness: 0.30, cameraIsLive: false)
        loading.readView(brightness: 0.001, cameraIsLive: false)
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 22), "the bright reading in between starts the count again")
    }

    func testOnceShownBlackWhileFramesArriveNeverBringsTheSpinnerBack() {
        var loading = CameraPictureLoading()
        loading.readView(brightness: 0.45, cameraIsLive: true)
        for _ in 0..<5 { loading.readView(brightness: 0.0, cameraIsLive: true) }
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 30), "a dim room or a covered lens with a live camera")
    }

    func testOnceShownTwoBlackReadingsWithoutFramesBringTheSpinnerBackUntilItShowsAgain() {
        var loading = CameraPictureLoading()
        loading.readView(brightness: 0.45, cameraIsLive: true)
        loading.readView(brightness: 0.001, cameraIsLive: false)
        loading.readView(brightness: 0.0, cameraIsLive: true)
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 20), "a reading with frames arriving starts the count again")
        loading.readView(brightness: 0.001, cameraIsLive: false)
        loading.readView(brightness: 0.0, cameraIsLive: false)
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: 21))
        loading.readView(brightness: 0.40, cameraIsLive: true)
        XCTAssertFalse(loading.showsSpinner(secondsSinceOpen: 22))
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
        XCTAssertFalse(stalled.showsSpinner(secondsSinceOpen: 12), "one dark reading")
        stalled.readSeen(brightness: 0.000, cameraIsLive: false)
        XCTAssertTrue(stalled.showsSpinner(secondsSinceOpen: 13))
        stalled.ownPictureDrew()
        XCTAssertFalse(stalled.showsSpinner(secondsSinceOpen: 14))
    }

    func testASeenReadingBeforeTheOwnPictureDrewChangesNothing() {
        var loading = CameraPictureLoading()
        loading.readSeen(brightness: 0.5, cameraIsLive: true)
        XCTAssertFalse(loading.pictureShows)
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: 1))
    }

    /// Review 1 of task 137, Minor 3: the screen reads the picture often only until it has shown once, every 0.2 s
    /// for the first 3 s and every 0.5 s after, and reads nothing while frames don't arrive (the camera is off in
    /// Split View or the background; nothing can change until they come, and the watch's ticks still read).
    func testQuickReadingsComeOnlyUntilThePictureHasShownOnceAndSlowDown() {
        var loading = CameraPictureLoading()
        XCTAssertLessThan(CameraPictureLoading.secondsBetweenReadings, CameraPictureWatch.secondsWhileWatching)
        XCTAssertEqual(loading.nextReading(secondsSinceOpen: 0, cameraIsLive: true),
                       .init(afterSeconds: CameraPictureLoading.secondsBetweenReadings, readsPicture: true))
        XCTAssertEqual(loading.nextReading(secondsSinceOpen: CameraPictureLoading.secondsOfQuickReadings + 0.1, cameraIsLive: true),
                       .init(afterSeconds: CameraPictureLoading.secondsBetweenSlowReadings, readsPicture: true))
        XCTAssertEqual(loading.nextReading(secondsSinceOpen: 1, cameraIsLive: false)?.readsPicture, false)
        XCTAssertEqual(CameraPictureLoading.secondsOfQuickReadings, 3)
        XCTAssertEqual(CameraPictureLoading.secondsBetweenSlowReadings, 0.5)
        loading.readView(brightness: 0.5, cameraIsLive: true)
        XCTAssertNil(loading.nextReading(secondsSinceOpen: 1, cameraIsLive: true))
        // Black again later: no quick readings, the watch's ticks read.
        loading.readView(brightness: 0.0, cameraIsLive: false)
        loading.readView(brightness: 0.0, cameraIsLive: false)
        XCTAssertTrue(loading.showsSpinner(secondsSinceOpen: 30))
        XCTAssertNil(loading.nextReading(secondsSinceOpen: 30, cameraIsLive: true))
    }
}
